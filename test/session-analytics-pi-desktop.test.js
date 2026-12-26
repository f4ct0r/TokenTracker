/**
 * PI-Desktop (`~/.pi-desktop/sessions/<session-id>.jsonl`) session-browser
 * reader test.
 *
 * The Electron harness writes one JSONL per session: a `type:"session"` header
 * then `type:"message"` records whose assistant `meta.usage` carries both the
 * token counts and the call's timing (`modelCall.durationMs` / `firstTokenMs`,
 * or the older `meta.responseDurationMs`). This suite builds synthetic trees
 * under a tempdir and verifies that the session browser:
 *   - maps meta.usage onto the shared token/performance shapes exactly once per
 *     message id, even across files
 *   - derives per-request TPS and first-token latency from the recorded timing
 *     and skips sub-threshold or untimed requests while keeping their tokens
 *   - counts inline sub-agent turns, tool calls and edit turns without storing
 *     prompt or tool text
 *   - plugs into buildSessionAnalytics from ~/.pi-desktop and feeds the
 *     per-tool (sourceTimings) and per-model (modelTimings) speed aggregations
 */
"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const {
  buildSessionAnalytics,
  listSessionsForBrowser,
  scanPiDesktopSessions,
  summarizeSessions,
} = require("../src/lib/session-analytics");
const { discoverPiDesktopSessionFiles, readPiDesktopSessions } = require("../src/lib/pi-desktop-session");
const { modelTimings, sourceTimings } = require("../src/lib/session-performance");

const T0 = Date.UTC(2026, 11, 26, 8, 0, 0);
const SECRET = "private prompt text and tool arguments";

function fixture(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "tt-pi-desktop-sessions-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  return home;
}

function sessionLines(sessionsDir, name, entries) {
  fs.mkdirSync(sessionsDir, { recursive: true });
  const file = path.join(sessionsDir, name);
  fs.writeFileSync(file, entries.map((entry) => JSON.stringify(entry)).join("\n") + "\n");
  return file;
}

function sessionHeader(sessionId, createdAt = T0) {
  return { type: "session", createdAt: new Date(createdAt).toISOString(), schema: 2, sessionId };
}

function userMessage(id, createdAt, text = "Summarize the change log") {
  return {
    type: "message",
    blocks: [{ text, type: "text" }],
    createdAt: new Date(createdAt).toISOString(),
    id,
    meta: { status: "complete" },
    role: "user",
  };
}

function assistantMessage({
  id,
  createdAt,
  model = "deepseek/deepseek-v4.1-flash",
  input = 100,
  output = 400,
  cacheRead = 0,
  cacheWrite = 0,
  reasoning = 0,
  total = null,
  durationMs = null,
  firstTokenMs = null,
  responseDurationMs = null,
  meta = {},
}) {
  const usage = {
    aggregation: "operation",
    cacheReadTokens: cacheRead,
    cacheWriteTokens: cacheWrite,
    inputTokens: input,
    outputTokens: output,
    reasoningTokens: reasoning,
    totalTokens: total ?? input + output + cacheRead + cacheWrite,
    modelId: model,
  };
  if (durationMs !== null || firstTokenMs !== null) {
    usage.modelCall = {
      ...(durationMs !== null ? { durationMs } : {}),
      ...(firstTokenMs !== null ? { firstTokenMs } : {}),
      stopReason: "toolUse",
    };
  }
  return {
    type: "message",
    blocks: [{ text: "answer", type: "text" }],
    createdAt: new Date(createdAt).toISOString(),
    id,
    meta: {
      modelId: model,
      providerId: "7475fc05-5216-43e7-aa4f-c032775156e6",
      status: "complete",
      usage,
      ...(responseDurationMs !== null ? { responseDurationMs } : {}),
      ...meta,
    },
    role: "assistant",
  };
}

function toolMessage(id, name, createdAt = T0 + 500) {
  return {
    type: "message",
    blocks: [{ name, type: "tool_call", args: { command: SECRET }, result: SECRET, completedAt: new Date(createdAt).toISOString(), durationMs: 120 }],
    createdAt: new Date(createdAt).toISOString(),
    id,
    meta: { status: "complete" },
    role: "tool",
  };
}

test("PI-Desktop usage maps once per message id and its timing yields TPS and TTFT", async (t) => {
  const home = fixture(t);
  const sessionsDir = path.join(home, ".pi-desktop", "sessions");
  const file = sessionLines(sessionsDir, "session-timed.jsonl", [
    sessionHeader("session-timed", T0),
    userMessage("u-1", T0 + 1000),
    // 400 output tokens over a 4 s call with a 1 s first token -> 100 TPS.
    assistantMessage({ id: "a-1", createdAt: T0 + 5000, output: 400, durationMs: 4000, firstTokenMs: 1000 }),
    toolMessage("t-1", "Edit", T0 + 6000),
    toolMessage("t-2", "Task", T0 + 7000),
    // Older log shape: only responseDurationMs, so no TTFT sample.
    assistantMessage({ id: "a-2", createdAt: T0 + 10000, output: 300, responseDurationMs: 2000, model: "stealth/space-bunny-alpha" }),
    // A copied message id is the same billed call, never a second one.
    assistantMessage({ id: "a-1", createdAt: T0 + 5000, output: 400, durationMs: 4000, firstTokenMs: 1000 }),
  ]);

  const files = discoverPiDesktopSessionFiles({ HOME: home, TOKENTRACKER_PI_DESKTOP_HOME: "" });
  assert.deepEqual(files, [file]);

  const rows = await readPiDesktopSessions(files);
  assert.equal(rows.length, 1);
  const row = rows[0];
  assert.equal(row.session_id, "session-timed");
  assert.equal(row.tokens.output_tokens, 700);
  assert.equal(row.tokens.total_tokens, 700 + 2 * 100);
  assert.equal(row.turns, 1);
  assert.equal(row.tool_calls, 2);
  assert.equal(row.edit_turns, 1);
  assert.equal(row.subagent_calls, 1);
  assert.equal(row.performance.estimated_request_count, 2);
  assert.equal(row.performance.estimated_output_tokens, 700);
  assert.equal(row.performance.estimated_duration_ms, 6000);
  assert.equal(row.performance.estimated_tokens_per_second, 700 / 6);
  assert.equal(row.performance.first_response_sample_count, 1);
  assert.equal(row.performance.first_response_ms, 1000);
  assert.equal(row.model_usage.find((model) => model.model === "deepseek/deepseek-v4.1-flash").performance.estimated_tokens_per_second, 100);
  assert.equal(row.model_usage.find((model) => model.model === "stealth/space-bunny-alpha").performance.first_response_sample_count, 0);
  assert.equal(JSON.stringify(listSessionsForBrowser(await scanPiDesktopSessions([file]))).includes(SECRET), false);
});

test("a copied transcript replaying message ids never bills the parent twice", async (t) => {
  const home = fixture(t);
  const sessionsDir = path.join(home, ".pi-desktop", "sessions");
  const replay = [
    sessionHeader("session-parent", T0),
    userMessage("u-1", T0 + 1000),
    assistantMessage({ id: "a-parent", createdAt: T0 + 5000, output: 400, durationMs: 4000, firstTokenMs: 1000 }),
  ];
  sessionLines(sessionsDir, "a-parent.jsonl", replay);
  sessionLines(sessionsDir, "b-copy.jsonl", [
    sessionHeader("session-copy", T0 + 60000),
    ...replay.slice(1),
    userMessage("u-copy", T0 + 61000),
    assistantMessage({ id: "a-copy", createdAt: T0 + 65000, output: 250, durationMs: 2500, input: 50 }),
  ]);

  const rows = await scanPiDesktopSessions(discoverPiDesktopSessionFiles({ HOME: home, TOKENTRACKER_PI_DESKTOP_HOME: "" }));
  assert.equal(rows.length, 2);
  const totals = rows.reduce((sum, row) => sum + row.tokens.output_tokens, 0);
  assert.equal(totals, 400 + 250);
  assert.equal(summarizeSessions(rows).summary.performance.estimated_request_count, 2);
});

test("sub-threshold or untimed calls keep their tokens but add no speed sample", async (t) => {
  const home = fixture(t);
  const sessionsDir = path.join(home, ".pi-desktop", "sessions");
  sessionLines(sessionsDir, "session-untimed.jsonl", [
    sessionHeader("session-untimed", T0),
    userMessage("u-1", T0 + 1000),
    // Under the 200-token floor.
    assistantMessage({ id: "a-small", createdAt: T0 + 2000, output: 150, durationMs: 3000, firstTokenMs: 500 }),
    // Under the 1 s duration floor.
    assistantMessage({ id: "a-fast", createdAt: T0 + 4000, output: 500, durationMs: 800 }),
    // Over the 1 h ceiling.
    assistantMessage({ id: "a-long", createdAt: T0 + 3_700_000, output: 500, durationMs: 3_600_001 }),
    // No timing recorded at all.
    assistantMessage({ id: "a-none", createdAt: T0 + 4_000_000, output: 500 }),
  ]);

  const files = discoverPiDesktopSessionFiles({ HOME: home, TOKENTRACKER_PI_DESKTOP_HOME: "" });
  const rows = await readPiDesktopSessions(files);
  assert.equal(rows.length, 1);
  const [row] = rows;
  assert.equal(row.tokens.output_tokens, 150 + 500 + 500 + 500);
  assert.equal(row.performance.estimated_request_count, 0);
  assert.equal(row.performance.estimated_tokens_per_second, null);
  // First-token latency is sampled independently of the request-size floor:
  // a short call still has a valid TTFT even though it adds no TPS sample.
  assert.equal(row.performance.first_response_sample_count, 1);
  assert.equal(row.performance.first_response_ms, 500);
  assert.deepEqual(row.performance_windows, []);
});

test("buildSessionAnalytics discovers ~/.pi-desktop and drives per-tool and per-model speed", async (t) => {
  const home = fixture(t);
  const sessionsDir = path.join(home, ".pi-desktop", "sessions");
  sessionLines(sessionsDir, "session-one.jsonl", [
    sessionHeader("session-one", T0),
    userMessage("u-1", T0 + 1000),
    assistantMessage({ id: "a-1", createdAt: T0 + 5000, output: 400, durationMs: 4000, firstTokenMs: 1000 }),
    assistantMessage({ id: "a-2", createdAt: T0 + 65000, output: 600, durationMs: 6000, firstTokenMs: 2000, model: "deepseek/deepseek-v4.1-flash" }),
  ]);

  const previousDsh = process.env.TOKENTRACKER_PI_DESKTOP_HOME;
  delete process.env.TOKENTRACKER_PI_DESKTOP_HOME;
  let rows;
  try {
    rows = await buildSessionAnalytics({ home, force: true });
  } finally {
    if (previousDsh === undefined) delete process.env.TOKENTRACKER_PI_DESKTOP_HOME;
    else process.env.TOKENTRACKER_PI_DESKTOP_HOME = previousDsh;
  }
  const piDesktopRows = rows.filter((row) => row.source === "pi-desktop");
  assert.equal(piDesktopRows.length, 1);
  const [row] = piDesktopRows;
  assert.equal(row.version, 33);
  assert.equal(row.tokens.output_tokens, 1000);
  assert.equal(row.performance.estimated_tokens_per_second, 100);
  assert.equal(row.performance.first_response_ms, 1500);

  const day = "2026-12-26";
  const timings = modelTimings(rows, (bucket) => bucket.hour_start?.startsWith(day));
  assert.deepEqual(
    timings.map((entry) => [entry.model, entry.output_tokens, entry.duration_ms, entry.requests]),
    [["deepseek/deepseek-v4.1-flash", 1000, 10000, 2]],
  );
  const perTool = sourceTimings(rows, (bucket) => bucket.hour_start?.startsWith(day));
  assert.deepEqual(
    perTool.map((entry) => [entry.source, entry.output_tokens, entry.duration_ms, entry.requests, entry.tokens_per_second]),
    [["pi-desktop", 1000, 10000, 2, 100]],
  );

  const summarized = summarizeSessions(rows, { from: day, to: day });
  assert.equal(summarized.summary.performance.estimated_tokens_per_second, 100);
});
