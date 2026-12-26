"use strict";

// Metadata-only PI-Desktop (Electron harness) session reader for the Sessions
// sidecar. Reuses the same flat transcript store the hourly reader scans:
//   ~/.pi-desktop/sessions/<session-id>.jsonl
//
// One JSONL per session: a `type:"session"` header, then `type:"message"`
// records. A model call's usage lives on `meta.usage` and its timing on
// `usage.modelCall` (`durationMs` / `firstTokenMs`) or the older
// `meta.responseDurationMs`, so every assistant message carries one request
// sample without reconstructing step boundaries.
//
// Never persists prompts, assistant bodies, tool arguments, or command output.

const fsp = require("node:fs/promises");
const path = require("node:path");
const { createPiDesktopPerformanceCollector, normalizePerformance } = require("./session-performance");
const { PI_DESKTOP_SOURCE, resolvePiDesktopSessionFiles } = require("./rollout");

const EDIT_TOOLS = new Set([
  "apply_patch",
  "edit",
  "write",
  "multiedit",
  "multi_edit",
  "notebookedit",
  "ops_edit",
  "ops_replace",
  "ops_write",
  "replace",
  "search_replace",
  "str_replace",
  "str_replace_editor",
  "strreplace",
  "write_file",
  "writefile",
]);
const AGENT_TOOLS = new Set(["task", "agent", "subagent", "spawn_agent", "spawn_subagent", "spawn_teammate"]);

const PI_DESKTOP_ACTIVE_GAP_MS = 30 * 60 * 1000;
const PI_DESKTOP_TITLE_LIMIT = 120;

function nonNegative(value) {
  const number = Number(value);
  return Number.isFinite(number) && number > 0 ? number : 0;
}

function count(value) {
  return Number.isFinite(Number(value)) ? Number(value) : 0;
}

function emptyUsage() {
  return {
    input_tokens: 0,
    cached_input_tokens: 0,
    cache_creation_input_tokens: 0,
    output_tokens: 0,
    reasoning_output_tokens: 0,
    total_tokens: 0,
  };
}

function addUsage(target, delta) {
  for (const field of Object.keys(delta)) target[field] = count(target[field]) + delta[field];
}

function usageDelta(usage) {
  const input = nonNegative(usage.inputTokens);
  const output = nonNegative(usage.outputTokens);
  const cacheRead = nonNegative(usage.cacheReadTokens);
  const cacheWrite = nonNegative(usage.cacheWriteTokens);
  const reasoning = nonNegative(usage.reasoningTokens);
  const reportedTotal = nonNegative(usage.totalTokens);
  return {
    input_tokens: input,
    cached_input_tokens: cacheRead,
    cache_creation_input_tokens: cacheWrite,
    output_tokens: output,
    // Reasoning is a subset of outputTokens in this harness; keep it as an
    // informational subset so pricing folds it instead of billing it twice.
    reasoning_output_tokens: reasoning,
    total_tokens: reportedTotal || input + output + cacheRead + cacheWrite,
  };
}

function modelNameOf(usage, meta) {
  const fromUsage = typeof usage?.modelId === "string" ? usage.modelId.trim() : "";
  if (fromUsage) return fromUsage;
  const fromMeta = typeof meta?.modelId === "string" ? meta.modelId.trim() : "";
  return fromMeta || `${PI_DESKTOP_SOURCE}-unknown`;
}

function blocksText(blocks) {
  if (!Array.isArray(blocks)) return "";
  let text = "";
  for (const block of blocks) {
    if (!block || typeof block !== "object") continue;
    if (block.type === "text" && typeof block.text === "string") {
      text += text ? `\n${block.text}` : block.text;
    }
  }
  return text.trim();
}

function toolMessageName(entry) {
  if (!Array.isArray(entry?.blocks)) return null;
  for (const block of entry.blocks) {
    if (!block || typeof block !== "object") continue;
    const name = block.name || block.toolName || block.tool;
    if (typeof name === "string" && name.trim()) return name.trim();
  }
  return null;
}

function withSkippedFileCount(rows, skippedFiles) {
  Object.defineProperty(rows, "skippedFiles", { value: skippedFiles, enumerable: false });
  return rows;
}

// Same pi-family home layout, without the per-project nesting: every transcript
// sits directly under ~/.pi-desktop/sessions.
function discoverPiDesktopSessionFiles(env = process.env) {
  return resolvePiDesktopSessionFiles(env);
}

function buildRow(filePath, text, seenIds) {
  const tokens = emptyUsage();
  const modelUsage = new Map();
  const buckets = new Map();
  const times = new Set();
  const modelsForEdits = new Map();
  const agentTypes = new Map();
  const performanceCollector = createPiDesktopPerformanceCollector();
  let sessionId = null;
  let title = null;
  let turns = 0;
  let edits = 0;
  let retries = 0;
  let toolCalls = 0;
  let subagentCalls = 0;
  let turnOpen = false;
  let hadEdit = false;
  let turnModel = "unknown";
  let lastPrompt = null;

  const closeTurn = () => {
    if (hadEdit) {
      edits += 1;
      modelsForEdits.set(turnModel, (modelsForEdits.get(turnModel) || 0) + 1);
    }
    hadEdit = false;
    turnOpen = false;
  };

  for (const line of text.split("\n")) {
    if (!line || !line.trim()) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue; // torn tail while the app is still writing
    }
    if (entry?.type === "session") {
      if (typeof entry.sessionId === "string" && entry.sessionId.trim()) sessionId = entry.sessionId.trim();
      const created = Date.parse(entry.createdAt);
      if (Number.isFinite(created)) times.add(created);
      continue;
    }
    if (entry?.type !== "message") continue;
    const ts = Date.parse(entry.createdAt);
    if (Number.isFinite(ts)) times.add(ts);
    const meta = entry.meta && typeof entry.meta === "object" ? entry.meta : null;

    if (entry.role === "user") {
      closeTurn();
      turnOpen = true;
      turns += 1;
      turnModel = "unknown";
      const prompt = blocksText(entry.blocks);
      if (title === null && prompt) title = prompt.slice(0, PI_DESKTOP_TITLE_LIMIT);
      if (lastPrompt && lastPrompt === prompt) retries += 1;
      lastPrompt = prompt || null;
      continue;
    }

    if (entry.role === "tool") {
      toolCalls += 1;
      const name = toolMessageName(entry);
      const key = name ? name.toLowerCase() : null;
      if (key && turnOpen && EDIT_TOOLS.has(key)) hadEdit = true;
      if (key && AGENT_TOOLS.has(key)) {
        subagentCalls += 1;
        agentTypes.set(key, (agentTypes.get(key) || 0) + 1);
      }
      continue;
    }

    if (entry.role !== "assistant") continue;
    const usage = meta && meta.usage && typeof meta.usage === "object" ? meta.usage : null;
    if (!usage) continue;
    const id = typeof entry.id === "string" && entry.id ? entry.id : null;
    // A copied/replayed message id is the same billed call, never a second one.
    if (id) {
      if (seenIds.has(id)) continue;
      seenIds.add(id);
    }

    const model = modelNameOf(usage, meta);
    const delta = usageDelta(usage);
    const modelRow = modelUsage.get(model) || { model, ...emptyUsage(), usage_events: 0 };
    addUsage(tokens, delta);
    addUsage(modelRow, delta);
    modelRow.usage_events += 1;
    modelUsage.set(model, modelRow);
    turnModel = model;

    // Request timing: the app records the call's wall time plus time-to-first
    // token (newer logs); older logs keep only responseDurationMs.
    const modelCall = usage.modelCall && typeof usage.modelCall === "object" ? usage.modelCall : null;
    const durationMs = Number.isFinite(Number(modelCall?.durationMs))
      ? Number(modelCall.durationMs)
      : (Number.isFinite(Number(meta?.responseDurationMs)) ? Number(meta.responseDurationMs) : null);
    const firstTokenMs = Number.isFinite(Number(modelCall?.firstTokenMs)) ? Number(modelCall.firstTokenMs) : null;
    if (Number.isFinite(ts) && durationMs !== null && durationMs > 0) {
      const start = ts - durationMs;
      performanceCollector.consumeUsage({
        model,
        outputTokens: delta.output_tokens,
        start,
        end: ts,
        firstToken: firstTokenMs !== null ? start + firstTokenMs : null,
      });
    }

    if (Number.isFinite(ts)) {
      const bucketTime = new Date(Math.floor(ts / 60000) * 60000).toISOString();
      const key = `${model}\u0000${bucketTime}`;
      const bucket = buckets.get(key) || { model, timestamp: bucketTime, ...emptyUsage(), usage_events: 0 };
      addUsage(bucket, delta);
      bucket.usage_events += 1;
      buckets.set(key, bucket);
    }
  }
  closeTurn();

  const identity = sessionId || path.basename(filePath, ".jsonl");
  if (!tokens.total_tokens && !turns) return null;

  const orderedTimes = [...times].sort((left, right) => left - right);
  let activeMs = 0;
  for (let index = 1; index < orderedTimes.length; index += 1) {
    const gap = orderedTimes[index] - orderedTimes[index - 1];
    if (gap > 0 && gap <= PI_DESKTOP_ACTIVE_GAP_MS) activeMs += gap;
  }
  const performance = performanceCollector.finish();
  const models = [...modelUsage.values()].map((row) => ({
    ...row,
    edit_turns: modelsForEdits.get(row.model) || 0,
    performance: performance.byModel.get(row.model) || normalizePerformance(),
  }));

  return {
    identity,
    files: [filePath],
    session_id: sessionId,
    title,
    // PI-Desktop's transcript header carries no cwd, so these sessions never
    // claim a project; the browser falls back to the transcript's directory.
    project_ref: null,
    model: models.length === 1 ? models[0].model : models.length > 1 ? "mixed" : `${PI_DESKTOP_SOURCE}-unknown`,
    model_usage: models,
    usage_buckets: [...buckets.values()],
    tokens,
    turns,
    edit_turns: edits,
    retry_turns: retries,
    subagent_calls: subagentCalls,
    subagent_types: Object.fromEntries([...agentTypes.entries()].sort()),
    usage_events: models.reduce((sum, row) => sum + count(row.usage_events), 0),
    tool_calls: toolCalls,
    started_at: orderedTimes.length ? new Date(orderedTimes[0]).toISOString() : null,
    ended_at: orderedTimes.length ? new Date(orderedTimes.at(-1)).toISOString() : null,
    active_ms: activeMs,
    performance: performance.performance,
    performance_windows: performance.windows,
    provenance: {
      source: "local-session-log",
      confidence: "observed",
      retry_confidence: "inferred",
      content_retained: false,
      usage: "pi-desktop-jsonl-metadata",
    },
  };
}

// One unreadable transcript must not hide the rest of the inventory; count it
// so the caller can keep the previous complete snapshot instead of caching a
// silently smaller one.
async function readPiDesktopSessions(filePaths) {
  const files = [...new Set((filePaths || []).filter(Boolean))].sort((a, b) => a.localeCompare(b));
  const seenIds = new Set();
  const rows = [];
  let skippedFiles = 0;
  for (const filePath of files) {
    let text;
    try {
      text = await fsp.readFile(filePath, "utf8");
    } catch {
      skippedFiles += 1;
      continue;
    }
    const row = buildRow(filePath, text, seenIds);
    if (row) rows.push(row);
  }
  return withSkippedFileCount(rows, skippedFiles);
}

module.exports = {
  discoverPiDesktopSessionFiles,
  readPiDesktopSessions,
};
