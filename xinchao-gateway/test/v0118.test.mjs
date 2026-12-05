// 0.1.18：测试者 11-30 日志（Aru，Claude 格式，渠道 /power/v1/messages，DEBUG_SHAPE=3）——
// Aru 的跨对话记忆在她每句最后贴一块「你们不是第一次认识。这些是你们过去对话里的片段……」（约 288 字），
// 她自己设的每句附加提示「context=【…」（约 133 字）也是单独一块。以前这两块都当成她说的话：
// TA 调工具的那几轮（工具结果 + 环境块 + 记忆块，她一个字没打）被当成她又说了一句，回传给心潮的也混着这两块。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fakeUpstream, fakeXinchao, startGateway, call, GW_KEY } from './helpers.mjs';
import { herText, classifyLast, tailUserTexts } from '../lib/turn.mjs';

const ENV = '<environment>\n地点：家里\n' + '备注'.repeat(400) + '\n</environment>';
const RECALL = '你们不是第一次认识。这些是你们过去对话里的片段，你自然想起了这些事。\n' + '以前的片段'.repeat(50);
const CTX = 'context=【你拥有海马体记忆系统，自由调用，无需CC提醒。' + '用法'.repeat(50) + '】';
const TAIL = '这是你们最近几段对话的尾部原话，用来接上用户还在继续的话题。\n' + '她：…'.repeat(60);
const DIARY = '这是你自己记下的最近的日子。把它当作你本来就记得的事：自然接上之前的进展。\n' + '11-29 …'.repeat(40);
const D = ['你们不是第一次认识', '这是你们最近几段对话的尾部原话', '这是你自己记下的最近的日子', 'context=【'];

test('herText：数组按块去，字符串按段落去；没配就原样', () => {
  const blocks = [{ type: 'tool_result', tool_use_id: 't1', content: 'ok' }, { type: 'text', text: ENV }, { type: 'text', text: CTX },
    { type: 'text', text: '好想你' }, { type: 'text', text: '\n' + RECALL }];
  assert.equal(herText(blocks, D), ENV + '\n好想你');
  assert.equal(herText(`今天好累\n\n${RECALL}\n\n${CTX}\n\n晚安`, D), '今天好累\n\n晚安');
  assert.equal(herText(RECALL, D), '');
  assert.equal(herText('原样\n\n不动', []), '原样\n\n不动');
  assert.equal(herText(blocks, []), [ENV, CTX, '好想你', '\n' + RECALL].join('\n'));
});

test('classifyLast / tailUserTexts：工具结果旁只剩环境块时还当「有字」（后面剥附注再判工具回合）；什么都不剩就是工具回合', () => {
  const body = (last) => ({ messages: [{ role: 'user', content: '在吗' }, { role: 'assistant', content: [{ type: 'tool_use', id: 't1', name: 'x', input: {} }] }, { role: 'user', content: last }] });
  const res = { type: 'tool_result', tool_use_id: 't1', content: 'ok' };
  assert.equal(classifyLast(body([res, { type: 'text', text: RECALL }]), 'anthropic', D).kind, 'tool');
  assert.equal(classifyLast(body([res, { type: 'text', text: RECALL }]), 'anthropic', []).kind, 'user');   // 以前的样子
  assert.deepEqual(tailUserTexts(body([res, { type: 'text', text: ENV }, { type: 'text', text: RECALL }]), 'anthropic', D), [ENV]);
});

// 流式 Claude 回复：一段字，或者调一次工具
const sseText = (t) => [
  'event: message_start\ndata: {"type":"message_start","message":{"id":"m","content":[]}}\n\n',
  'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}\n\n',
  `event: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":${JSON.stringify(t)}}}\n\n`,
  'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n',
  'event: message_stop\ndata: {"type":"message_stop"}\n\n',
].join('');
const sseTool = [
  'event: message_start\ndata: {"type":"message_start","message":{"id":"m","content":[]}}\n\n',
  'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t1","name":"listMCPTools","input":{}}}\n\n',
  'event: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{}"}}\n\n',
  'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}\n\n',
  'event: message_stop\ndata: {"type":"message_stop"}\n\n',
].join('');

async function setup(overrides = {}, replies = []) {
  let k = 0;
  const up = await fakeUpstream((req, res) => { res.writeHead(200, { 'content-type': 'text/event-stream' }); res.end(replies[k++] || sseText('嗯。')); });
  const xc = await fakeXinchao();
  const g = await startGateway({ upstreamUrl: up.url, xinchaoUrl: xc.url,
    overrides: { UPSTREAM_POWER_URL: up.url, UPSTREAM_POWER_KEY: 'pw-key', ...overrides } });
  return { up, xc, g, close: async () => { await g.close(); await up.close(); await xc.close(); } };
}
const send = (g, messages) => call(g.base, '/power/v1/messages', { key: null, headers: { 'x-api-key': GW_KEY, 'anthropic-version': '2023-06-01' },
  body: { model: 'claude-x', max_tokens: 1024, stream: true, system: '你是他。', messages } });

test('测试者那种工具回合：她说一句 → TA 调工具 → 工具结果 + 环境块 + 记忆块（她没打字）= 工具回合，只回传一次、只算她说了一次', async () => {
  const s = await setup({ DROP_PREFIXES: D.join('|') }, [sseTool, sseText('找到了。')]);
  try {
    const m1 = [{ role: 'user', content: [{ type: 'text', text: ENV }, { type: 'text', text: '帮我看看工具' }, { type: 'text', text: RECALL }] }];
    await send(s.g, m1);
    const m2 = [...m1, { role: 'assistant', content: [{ type: 'tool_use', id: 't1', name: 'listMCPTools', input: {} }] },
      { role: 'user', content: [{ type: 'tool_result', tool_use_id: 't1', content: '工具清单' }, { type: 'text', text: ENV }, { type: 'text', text: RECALL }] }];
    await send(s.g, m2);
    await s.g.gw.settle();
    assert.equal(s.xc.calls.heartbeat.length, 1);
    assert.equal(s.xc.calls.event.length, 1);
    assert.match(s.xc.calls.event[0].exchange, /^她说：帮我看看工具\n他回：找到了。/);
    assert.ok(!s.xc.calls.event[0].exchange.includes('你们不是第一次认识'));
    const logs = s.g.logs.join('\n');
    assert.match(logs, / turn ok kind=her chars=6/);
    assert.match(logs, / turn ok kind=tool/);
    // 渠道 + Claude 格式：上游收到 /v1/messages、x-api-key 是这个渠道的钥匙；发给模型的那份记忆块原样还在
    assert.equal(s.up.calls[0].url, '/v1/messages');
    assert.equal(s.up.calls[0].headers['x-api-key'], 'pw-key');
    assert.ok(JSON.stringify(s.up.calls[1].json.messages.at(-1)).includes('你们不是第一次认识'));
  } finally { await s.close(); }
});

test('测试者那种语音轮：语音回执 + 环境块 + 自己的附加提示 + 她的话 + 记忆块，回传只有她的话', async () => {
  const s = await setup({ DROP_PREFIXES: D.join('|') });
  try {
    await send(s.g, [{ role: 'user', content: '在吗' },
      { role: 'assistant', content: [{ type: 'tool_use', id: 'v1', name: 'generateVoice', input: { filename: 'a.mp3', text: '在呢' } }] },
      { role: 'user', content: [{ type: 'tool_result', tool_use_id: 'v1', content: 'voice sent' }, { type: 'text', text: ENV }, { type: 'text', text: CTX },
        { type: 'text', text: '今天下雨了' }, { type: 'text', text: RECALL }] }]);
    await s.g.gw.settle();
    assert.equal(s.xc.calls.heartbeat.length, 1);
    assert.match(s.xc.calls.event[0].exchange, /^她说：今天下雨了\n/);
    assert.ok(!/context=|你们不是第一次认识/.test(s.xc.calls.event[0].exchange));
  } finally { await s.close(); }
});

test('默认认得 Aru 记忆功能的三种块（跨对话记忆、最近对话尾部、最近的日记），三块都在也只剩她的话', async () => {
  const s = await setup();
  try {
    await send(s.g, [{ role: 'user', content: [{ type: 'text', text: ENV }, { type: 'text', text: TAIL }, { type: 'text', text: '我回来啦' }, { type: 'text', text: DIARY }, { type: 'text', text: RECALL }] }]);
    await s.g.gw.settle();
    assert.equal(s.xc.calls.event[0].exchange.split('\n')[0], '她说：我回来啦');
  } finally { await s.close(); }
});

test('默认就认得 Aru 跨对话记忆；没写进 DROP_PREFIXES 的自己的提示照旧算她的话；DROP_PREFIXES= 留空就都不去', async () => {
  const msgs = [{ role: 'user', content: [{ type: 'text', text: CTX }, { type: 'text', text: '早' }, { type: 'text', text: RECALL }] }];
  let s = await setup();
  try {
    await send(s.g, msgs); await s.g.gw.settle();
    assert.ok(s.xc.calls.event[0].exchange.includes('context=【'));
    assert.ok(!s.xc.calls.event[0].exchange.includes('你们不是第一次认识'));
  } finally { await s.close(); }
  s = await setup({ DROP_PREFIXES: '' });
  try {
    await send(s.g, msgs); await s.g.gw.settle();
    assert.ok(s.xc.calls.event[0].exchange.includes('你们不是第一次认识'));
  } finally { await s.close(); }
});
