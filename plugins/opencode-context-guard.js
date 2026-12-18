// opencode-context-guard — distilled from sagarxmodder/opencode-unlimited-termux
// (opencode-unlimited-lane, MIT). Keeps only the context engine: pre-flight
// trim, output-token cap, force-compact + auto-resume on the context wall.
// WARP recycle / model failover are dropped on purpose — the local
// opencode2api proxy on :8080 already rotates models and exits.
//
// opencode 1.19.5 (v1 plugin API).

import { appendFileSync, mkdirSync } from "node:fs"
import { dirname, join } from "node:path"

const DEFAULTS = {
  contextLimit: 60_000,
  outputLimit: 8_000,
  outputFloor: 4_096,
  compactAt: 0.72,
  cooldownMs: 120_000,
  retryCooldownMs: 15_000,
  maxResumes: 3,
}

const CONTEXT_ERROR =
  /maximum context length|requested token count exceeds|too many tokens|context length|prompt is too long|reduce the length of the messages/i

function textTokens(text) {
  let ascii = 0
  let wide = 0
  for (let i = 0; i < text.length; i += 1) {
    if (text.charCodeAt(i) < 128) ascii += 1
    else wide += 1
  }
  return Math.ceil(ascii / 4 + wide)
}

function partTokens(part) {
  if (!part || typeof part !== "object") return 0
  if (part.type === "text" || part.type === "reasoning") return textTokens(String(part.text ?? ""))
  if (part.type === "tool") {
    const state = part.state ?? {}
    let tokens = textTokens(String(part.tool ?? "")) + textTokens(String(state.title ?? ""))
    for (const value of [state.input, state.output]) {
      if (typeof value === "string") tokens += textTokens(value)
      else if (value && typeof value === "object") {
        try {
          tokens += textTokens(JSON.stringify(value))
        } catch {}
      }
    }
    return tokens
  }
  if (part.type === "file") return 400
  return 0
}

function estimateTokens(message) {
  let tokens = 4
  for (const part of message?.parts ?? []) tokens += partTokens(part)
  return tokens
}

function errorText(error) {
  if (!error) return ""
  if (typeof error === "string") return error
  const text =
    error?.message ??
    error?.data?.message ??
    error?.error?.message ??
    error?.cause?.message ??
    error?.name
  if (text) return String(text)
  try {
    return JSON.stringify(error).slice(0, 400)
  } catch {
    return ""
  }
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

export const OpenCodeContextGuardPlugin = async (input) => {
  const client = input?.client ?? {}
  const directory = input?.directory ?? process.cwd()
  const cfg = { ...DEFAULTS }
  const home = process.env.HOME ?? ""
  const logFile = home ? join(home, ".local/share/opencode/context-guard.log") : ""

  const budgets = new Map()
  const used = new Map()
  const resumes = new Map()
  const compacting = new Set()
  const lastCompact = new Map()
  const lastRetry = new Map()

  const log = (line) => {
    if (!logFile) return
    try {
      mkdirSync(dirname(logFile), { recursive: true })
      appendFileSync(logFile, `[${new Date().toISOString()}] ${line}\n`)
    } catch {}
  }

  const describe = (model) => (model ? `${model.providerID}/${model.modelID}` : "?")

  function setBudget(sessionID, model, limit) {
    const context = Math.max(1, Number(limit?.context ?? cfg.contextLimit))
    const output = Math.max(
      cfg.outputFloor,
      Number(limit?.output ?? Math.min(cfg.outputLimit, Math.floor(context / 4))),
    )
    budgets.set(sessionID, {
      context,
      output,
      providerID: model?.providerID,
      modelID: model?.modelID,
    })
  }

  // Pre-flight trim: provider rejects the whole request when the prompt is
  // longer than the window, so keep newest turns + task anchor, elide middle.
  function fitMessages(sessionID, messages) {
    if (!Array.isArray(messages) || messages.length === 0) return 0
    const budget = budgets.get(sessionID)
    const limit = Math.max(2_048, budget?.context ?? cfg.contextLimit)
    const reserve = Math.max(budget?.output ?? cfg.outputFloor, cfg.outputFloor)
    const room = Math.max(1_024, limit - reserve)
    const sizes = messages.map((message) => estimateTokens(message))
    const total = sizes.reduce((sum, size) => sum + size, 0)
    if (total <= room * 0.92) return total

    const keep = []
    let usedTokens = 0
    for (let index = messages.length - 1; index >= 0; index -= 1) {
      const size = sizes[index]
      if (keep.length > 0 && usedTokens + size > room) break
      if (keep.length === 0 && size > room) {
        const message = messages[index]
        const parts = Array.isArray(message?.parts)
          ? message.parts.filter((part) => part?.type === "text")
          : []
        const text = parts.map((part) => String(part.text ?? "")).join("\n")
        const keepChars = Math.max(2_000, Math.floor(room * 3))
        message.parts = [
          {
            type: "text",
            text: `[context-guard: earlier text elided to fit the context window]\n${text.slice(-keepChars)}`,
          },
        ]
        keep.unshift(index)
        usedTokens = estimateTokens(message)
        break
      }
      keep.unshift(index)
      usedTokens += size
      if (index === 0) break
    }

    if (keep.length > 0 && keep[0] > 0) {
      const anchor = sizes[0]
      if (usedTokens + anchor <= room) {
        keep.unshift(0)
        usedTokens += anchor
      }
    }

    const kept = new Set(keep)
    const removed = messages.length - kept.size
    const next = messages.filter((_message, index) => kept.has(index))
    if (next.length === 0) return total

    const first = next[0]
    const parts = Array.isArray(first?.parts) ? first.parts : []
    const note = `[context-guard: ${removed} older messages dropped so this request fits the model's context window. Continue from the newest messages.]`
    const textPart = parts.find((part) => part?.type === "text")
    if (textPart) textPart.text = `${note}\n\n${String(textPart.text ?? "")}`
    else first.parts = [{ type: "text", text: note }, ...parts]

    messages.length = 0
    for (const message of next) messages.push(message)
    log(`trimmed ${sessionID}: dropped ${removed}, ~${usedTokens}/${room} tokens (was ${total})`)
    return usedTokens
  }

  async function compact(sessionID, reason, force = false) {
    if (compacting.has(sessionID)) return false
    const now = Date.now()
    if (!force && now - (lastCompact.get(sessionID) ?? 0) < cfg.cooldownMs) return false
    compacting.add(sessionID)
    lastCompact.set(sessionID, now)
    const model = budgets.get(sessionID)
    try {
      log(`compacting ${sessionID} (${reason})`)
      try {
        await client.session.abort({ path: { id: sessionID }, query: { directory } })
      } catch {}
      await sleep(250)
      await client.session.summarize({
        path: { id: sessionID },
        body: { providerID: model?.providerID ?? "", modelID: model?.modelID ?? "" },
        query: { directory },
      })
      return true
    } catch (error) {
      log(`compact failed: ${errorText(error)}`)
      return false
    } finally {
      compacting.delete(sessionID)
    }
  }

  async function resume(sessionID) {
    const count = resumes.get(sessionID) ?? 0
    if (count >= cfg.maxResumes) {
      log(`resume budget exhausted for ${sessionID}`)
      return false
    }
    resumes.set(sessionID, count + 1)
    const model = budgets.get(sessionID)
    try {
      log(`resuming ${sessionID} on ${describe(model)}`)
      await client.session.prompt({
        path: { id: sessionID },
        body: {
          parts: [{ type: "text", text: "continue", synthetic: true }],
          ...(model?.providerID && model?.modelID
            ? { model: { providerID: model.providerID, modelID: model.modelID } }
            : {}),
        },
        query: { directory },
      })
      return true
    } catch (error) {
      log(`resume failed: ${errorText(error)}`)
      return false
    }
  }

  async function handleContextWall(sessionID, message) {
    const now = Date.now()
    if (now - (lastRetry.get(sessionID) ?? 0) < cfg.retryCooldownMs) return
    lastRetry.set(sessionID, now)
    log(`context wall ${sessionID}: ${message.slice(0, 160)}`)
    await compact(sessionID, "context wall", true)
    await resume(sessionID)
  }

  const hooks = {
    async event({ event }) {
      try {
        const props = event?.properties ?? event?.data ?? {}
        const sessionID = props.sessionID ?? props.info?.sessionID ?? props.part?.sessionID
        const type = String(event?.type ?? "")

        if (type === "session.compacted" || type === "session.compaction.finished") {
          if (sessionID) {
            used.delete(sessionID)
            resumes.delete(sessionID)
            log(`compaction finished ${sessionID}`)
          }
          return
        }

        if (type === "session.error") {
          const message = errorText(props.error)
          if (sessionID && CONTEXT_ERROR.test(message)) await handleContextWall(sessionID, message)
          return
        }

        if (type !== "message.updated") return
        const info = props.info
        if (!info || info.role !== "assistant") return
        if (!sessionID) return

        const failure = errorText(info.error?.data?.message ?? info.error?.data?.error ?? "")
        if (failure && CONTEXT_ERROR.test(failure)) {
          await handleContextWall(sessionID, failure)
          return
        }

        const tokens = info.tokens
        if (!tokens) return
        const total =
          (tokens.input ?? 0) +
          (tokens.output ?? 0) +
          (tokens.reasoning ?? 0) +
          (tokens.cache?.read ?? 0) +
          (tokens.cache?.write ?? 0)
        if (total < 1_000) return
        used.set(sessionID, total)
        const budget = budgets.get(sessionID)
        if (budget) {
          const ratio = total / Math.max(1, budget.context - budget.output)
          if (ratio >= cfg.compactAt) await compact(sessionID, `${(ratio * 100).toFixed(1)}% full`)
        }
      } catch (error) {
        log(`event handler failed: ${errorText(error)}`)
      }
    },

    async "chat.params"(params, output) {
      try {
        const sessionID = params?.sessionID
        const model = params?.model
        if (!sessionID || !model?.providerID || !model?.id) return
        setBudget(
          sessionID,
          { providerID: model.providerID, modelID: model.id },
          model.limit?.context
            ? { context: Number(model.limit.context), output: Number(model.limit.output) || undefined }
            : undefined,
        )
        const budget = budgets.get(sessionID)
        if (!budget) return
        const remaining = budget.context - (used.get(sessionID) ?? 0)
        const cap = Math.max(1_024, Math.min(budget.output, remaining - 1_024))
        if (!Number.isFinite(cap) || cap <= 0) return
        if (typeof output?.maxOutputTokens !== "number" || output.maxOutputTokens > cap) {
          output.maxOutputTokens = cap
        }
      } catch (error) {
        log(`chat.params failed: ${errorText(error)}`)
      }
    },

    async "experimental.chat.messages.transform"(params, output) {
      try {
        const messages = Array.isArray(output?.messages) ? output.messages : []
        if (messages.length === 0) return
        const sessionID =
          params?.sessionID ?? output?.sessionID ?? messages[messages.length - 1]?.info?.sessionID ?? ""
        if (!sessionID) return
        if (!budgets.has(sessionID)) {
          const info = messages[messages.length - 1]?.info ?? {}
          const providerID = info.providerID
          const modelID = info.modelID ?? info.model?.id
          if (providerID && modelID) setBudget(sessionID, { providerID, modelID })
        }
        fitMessages(sessionID, messages)
      } catch (error) {
        log(`message trim failed: ${errorText(error)}`)
      }
    },

    async "experimental.session.compacting"(_input, output) {
      try {
        output.context.push(
          "Preserve every user decision, file path, command, error, and next step. Never drop task state.",
        )
      } catch {}
    },

    async "experimental.compaction.autocontinue"(_input, output) {
      output.enabled = true
    },
  }

  log("context-guard ready")
  return hooks
}

export default OpenCodeContextGuardPlugin
