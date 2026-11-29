// 0.1.17：Issue #1（Aru iOS 0.8）——她的话一条，中间夹一条 system，最后一条整条是 <environment>…</environment>。
// 以前往回找她的话碰到 system 就停，只拿到环境块，剥完 0 字，算成 skip why=annotation。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fakeUpstream, fakeXinchao, startGateway, call } from './helpers.mjs';
import { tailUserTexts } from '../lib/turn.mjs';

const ENV = '<environment>\n地点：家里\n天气：小雨，' + '备注'.repeat(300) + '\n</environment>';
const SYS = '记忆召回：' + '以前的事'.repeat(80);
const body = () => ({ model: 'm1', messages: [
  { role: 'system', content: '你是他。' }, { role: 'user', content: '早' }, { role: 'assistant', content: '早呀' },
  { role: 'user', content: '今天好累\n\n<sent_at 2026-11-28 19:50>' }, { role: 'system', content: SYS }, { role: 'user', content: ENV },
] });

test('中间夹 system：她那条和环境块都收进来，system 不收；碰到 TA 的回复照旧停', () => {
  assert.deepEqual(tailUserTexts(body(), 'openai'), ['今天好累\n\n<sent_at 2026-11-28 19:50>', ENV]);
  assert.deepEqual(tailUserTexts({ messages: [{ role: 'user', content: '旧' }, { role: 'assistant', content: 'x' }, { role: 'system', content: 's' }, { role: 'user', content: '新' }] }, 'openai'), ['新']);
});

test('STRIP_TAGS=*：认成她说话，回传只有她那几个字，召回块不当她的话', async () => {
  const up = await fakeUpstream();
  const xc = await fakeXinchao();
  const g = await startGateway({ upstreamUrl: up.url, xinchaoUrl: xc.url, overrides: { DEBUG_SHAPE: '1', STRIP_TAGS: '*' } });
  try {
    await call(g.base, '/v1/chat/completions', { body: body() });
    await g.gw.settle();
    assert.equal(xc.calls.heartbeat.length, 1);
    assert.equal(xc.calls.event.length, 1);
    assert.match(xc.calls.event[0].exchange, /^她说：今天好累\n他回：/);
    assert.ok(!xc.calls.event[0].exchange.includes('以前的事') && !xc.calls.event[0].exchange.includes('家里'));
    const logs = g.logs.join('\n');
    assert.match(logs, / turn ok kind=her chars=4/);
    assert.ok(!/why=annotation/.test(logs));
  } finally { await g.close(); await up.close(); await xc.close(); }
});
