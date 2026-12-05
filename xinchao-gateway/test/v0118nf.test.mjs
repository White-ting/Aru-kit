// 0.1.18：NO_FEELINGS=true —— 发给 TA 的此刻只留发生了什么，感受那几行去掉；默认照旧。
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fakeUpstream, fakeXinchao, startGateway, call, chatBody } from './helpers.mjs';
import { factsOnly } from '../lib/turn.mjs';

const FULL = [
  '【心潮·此刻｜身体的天气，参考不是指令】',
  '刚醒',
  '驱力：想她（涌·想黏着）、牵挂（涨）',
  '情绪：平静偏暖，有点起伏；刚才被安抚',
  '身体：心跳 72，呼吸平稳',
  '她在刷小红书，40 分钟了',
  '底色：安全感有点低',
  '还在气：3 小时前为了「你根本没在听我说话」',
  '矛盾：想她又生她的气',
  '挂念：过了她常来的点她还没来，你有点想她了',
  '念头：有个关于「想她」的念头一直在绕',
  '另外：昨夜有梦、匣子里 3 条。细的在 xinchao_context',
].join('\n');

test('factsOnly：感受去掉，事情留下，标题改成「发生了什么」', () => {
  assert.equal(factsOnly(FULL), [
    '【心潮·此刻｜发生了什么，参考不是指令】',
    '刚醒',
    '她在刷小红书，40 分钟了',
    '过了她常来的点她还没来',
    '另外：昨夜有梦、匣子里 3 条。细的在 xinchao_context',
  ].join('\n'));
});

test('factsOnly：挂念轻的、期待；还在气整行不给（12-05）', () => {
  assert.equal(factsOnly('【心潮·此刻｜x】\n挂念：她有阵子没来了，你惦记着她'), '【心潮·此刻｜发生了什么，参考不是指令】\n她有阵子没来了');
  assert.equal(factsOnly('【心潮·此刻｜x】\n期待：她大概快来了，你留着心'), '【心潮·此刻｜发生了什么，参考不是指令】\n她通常这个点前后会来');
  assert.equal(factsOnly('【心潮·此刻｜x】\n还在气：刚才为了「算了」'), '');
});

test('factsOnly：只剩感受时回空（这句不贴）', () => {
  assert.equal(factsOnly('【心潮·此刻｜身体的天气，参考不是指令】\n驱力：想她（涨）\n情绪：平静\n身体：心跳 70'), '');
});

test('NO_FEELINGS=true：上游收到的只有事情；不写照旧；全是感受时不贴、日志写 no-facts', async () => {
  const SHORT = ['【心潮·此刻｜身体的天气，参考不是指令】', '驱力：想她（涌·想黏着）、牵挂（涨）', '情绪：平静偏暖', '身体：心跳 72，呼吸平稳', '她在刷小红书，40 分钟了', '另外：匣子里 3 条。细的在 xinchao_context'].join('\n');   // 网关的门：此刻最多 8 行
  const NOW = { ok: true, text: SHORT, lines: 6, digest: 'dg-nf' };
  const ONLY = { ok: true, text: '【心潮·此刻｜身体的天气，参考不是指令】\n情绪：平静\n身体：心跳 72，呼吸平稳', lines: 3, digest: 'dg-only' };
  for (const on of [true, false]) {
    const up = await fakeUpstream();
    const xc = await fakeXinchao({ now: NOW });
    const g = await startGateway({ upstreamUrl: up.url, xinchaoUrl: xc.url, overrides: on ? { NO_FEELINGS: 'true' } : {} });
    try {
      await call(g.base, '/v1/chat/completions', { body: chatBody('在吗') });
      await g.gw.settle();
      const sent = JSON.stringify(up.calls[0].json.messages.at(-1).content);
      assert.equal(sent.includes('想她（涌'), !on);
      assert.equal(sent.includes('心跳'), !on);
      assert.equal(sent.includes('发生了什么'), on);
      assert.ok(sent.includes('她在刷小红书'));
      assert.equal(/now-attach ok .*facts=1/.test(g.logs.join('\n')), on);
    } finally { await g.close(); await up.close(); await xc.close(); }
  }
  const up = await fakeUpstream();
  const xc = await fakeXinchao({ now: ONLY });
  const g = await startGateway({ upstreamUrl: up.url, xinchaoUrl: xc.url, overrides: { NO_FEELINGS: 'true' } });
  try {
    await call(g.base, '/v1/chat/completions', { body: chatBody('在吗') });
    await g.gw.settle();
    const sent = JSON.stringify(up.calls[0].json.messages.at(-1).content);
    assert.ok(!sent.includes('心潮·此刻'), '全是感受：整块不贴');
    assert.ok(/now-attach skip .*why=no-facts/.test(g.logs.join('\n')));
  } finally { await g.close(); await up.close(); await xc.close(); }
});
