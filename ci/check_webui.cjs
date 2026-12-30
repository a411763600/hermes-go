// Standalone test client launched by check_webui.py for one ephemeral server.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

async function check() {
  const base = process.argv[2];
  assert.match(base, /^http:\/\/127\.0\.0\.1:\d+\/$/);
  const origin = new URL(base).origin;
  const html = await (await fetch(base, {redirect: 'error'})).text();
  assert.ok(html.includes('id="msg"'), 'Missing WebUI composer');
  const config = html.match(/<script>(window\.__HERMES_CONFIG__=.*?)<\/script>/)[1];
  const csrf = html.match(/<script>(\(function\(\)\{\s*var cfg=window\.__HERMES_CONFIG__[\s\S]*?)<\/script>/)[1];
  const image = [];
  const page = {
    URL, Headers, AbortController, TextDecoder, btoa, navigator: {}, location: {origin},
    document: {baseURI: base, getElementById: id => id === 'msg' ? {value: ''} : null},
    setTimeout, clearTimeout,
    fetch: async (url, opts) => {
      assert.equal(new URL(url).origin, origin);
      return fetch(url, opts);
    },
    HermesGoChannel: {postMessage: msg => {
      const frame = JSON.parse(msg);
      if (frame.mediaId === 'media') image.push(Buffer.from(frame.part, 'base64'));
      else page.result = frame;
    }},
  };
  page.window = page.top = page;
  vm.createContext(page);
  for (const source of [config, csrf, fs.readFileSync('assets/hermes_bridge.js', 'utf8')]) {
    vm.runInContext(source, page);
  }

  async function call(op, args = {}) {
    await page.HermesGo.request({op, id: op, args});
    assert.equal(page.result.id, op);
    assert.ok(page.result.ok, op + ': ' + page.result.error);
    return page.result.data;
  }
  assert.equal((await call('probe')).ready, true);
  assert.ok(Array.isArray((await call('list')).sessions));
  assert.ok(Array.isArray((await call('models')).groups));
  const session = await call('new', {model:'preview-small', model_provider:'custom'});
  assert.equal(session.model,'preview-small');
  const changed = await call('setModel', {
    sessionId:session.id, model:'preview-large', model_provider:'custom',
  });
  assert.equal(changed.model, 'preview-large');
  const loaded = await call('load', {sessionId: session.id});
  assert.equal(loaded.id, session.id);
  assert.ok(Array.isArray(loaded.messages));
  assert.equal(loaded.model,'preview-large');
  assert.equal(loaded.model_provider,'custom');
  assert.equal(loaded.input_tokens,0);
  assert.equal(loaded.output_tokens,0);
  const stats = await call('insights', {days:30});
  assert.equal(stats.period_days, 30);
  assert.equal(stats.daily_tokens.length, 30);
  assert.equal(stats.total_tokens, stats.total_input_tokens + stats.total_output_tokens);
  const dates = await call('insights', {start:'2024-02-28', end:'2024-03-01'});
  assert.equal(dates.mode,'custom');
  assert.equal(dates.period_days,3);
  assert.equal((await call('skills')).total_invocations, 5);
  const path = Buffer.from(process.argv[3], 'base64').toString('utf8');
  const media = await call('media', {sessionId:session.id, path});
  const expected = fs.readFileSync('assets/hermes_go.png');
  assert.equal(media.length, expected.length);
  assert.ok(Buffer.concat(image).equals(expected), 'Image bytes changed');
  console.log('WebUI integration passed: probe, list, models, new, update route, load, usage, insights, skills, media');
}
check().catch(e => {
  console.error(e.message);
  process.exitCode = 1;
});
