'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const read = name => readFileSync(path.join(__dirname, '..', name), 'utf8');
const bridge = read('assets/hermes_bridge.js');
// Use the actual pinned WebUI CSRF wrapper, not an imitation. No network,
// credentials, actual agent or global browser state are needed.
const index = read('upstream/webui/static/index.html');
const csrf = index.match(/<script>(\(function\(\)\{\s*var cfg=window\.__HERMES_CONFIG__[\s\S]*?)<\/script>/)[1];
const json = (data, status = 200) => Response.json(data, {status});
const equal = assert.deepStrictEqual;
const auth = {auth_enabled: true, logged_in: true};
const turn = {sessionId: 'one', streamId: 'stream'};
const send = {sessionId: 'one', text: '你好\n"🍍"', key: 'go-a8b7'};
const next = () => new Promise(resolve => setImmediate(resolve));

function fake(routes = {}, {login = false} = {}) {
  const calls = [], output = [];
  const field = {value: ''};
  let n = 0;
  const page = {
    URL, Headers, AbortController, TextDecoder, btoa, navigator: {},
    location: {origin: 'https://example.invalid'},
    document: {
      baseURI: 'https://example.invalid/hermes/',
      getElementById: id => id === (login ? 'login-form' : 'msg') ? field : null,
    },
    __HERMES_CONFIG__: {csrfToken: 'page-local-placeholder'},
    __HERMES_WEBUI_BUNDLE_VERSION__: '0.52.797',
    HermesGoChannel: {postMessage: data => output.push(JSON.parse(data))},
    S: {session: {session_id: 'one'}, activeProfile: 'default'},
    // Advance only the recovery delays. Leave fetch/read deadlines intact.
    setTimeout: (cb, ms) => setTimeout(cb, ms <= 10000 ? 0 : ms),
    clearTimeout,
    fetch: async (href, params) => {
      const url = new URL(href);
      const route = url.pathname.replace('/hermes/api/', '');
      calls.push({route, params, url});
      if (routes[route]) return routes[route](params, url);
      if (route === 'auth/status') return json(auth);
      throw new Error('Unexpected route ' + route);
    },
  };
  page.top = page.window = page;
  vm.createContext(page);
  vm.runInContext(csrf, page);
  vm.runInContext(bridge, page);
  async function request(op, args) {
    const id = String(++n);
    await page.HermesGo.request({id, op, args});
    const response = output.find(msg => msg.id === id);
    assert.ok(response, 'missing reply to ' + op);
    return response;
  }
  async function get(op, args) {
    const response = await request(op, args);
    assert.ok(response.ok, response.error);
    return response.data;
  }
  const events = () => output.filter(msg => msg.event);
  async function terminal() {
    for (let count = 0; count < 100; count++) {
      const end = events().find(msg => ['error', 'done'].includes(msg.event));
      if (end) return end;
      await new Promise(resolve => setTimeout(resolve, 2));
    }
    assert.fail('no terminal event');
  }
  return {page, calls, field, output, request, get, events, terminal};
}

test('preview uses the current WebUI path, session and snapshot, in bounded frames', async () => {
  const path = '/tmp/图&1.png', snap = 'a'.repeat(64);
  const bytes = new Uint8Array(80001).fill(71);
  const f = fake({media: (params, url) => {
    equal(url.pathname, '/hermes/api/media');
    equal(Object.fromEntries(url.searchParams), {path, session_id:'one',snap});
    equal(params.redirect,'error');
    equal(params.credentials,'same-origin');
    return new Response(bytes,{headers:{'Content-Type':'image/png'}});
  }});
  await f.get('probe');
  const response = await f.request('media',{path,sessionId:'one',snap});
  equal(response.data, {length:bytes.length});
  const frames = f.output.filter(m=>m.mediaId===response.id);
  assert.ok(frames.length>1);
  equal(Buffer.concat(frames.map(m=>Buffer.from(m.part,'base64'))),Buffer.from(bytes));
});

test('media rejects external paths, wrong formats and oversized responses',async()=>{
  const f=fake({media: (_,url)=>url.searchParams.get('path')==='/tmp/1.png'
    ? json({}) : new Response('x',{headers:{'Content-Type':'image/png','Content-Length':'14000000'}})});
  await f.get('probe');
  for(const path of ['https://example.invalid/1.jpg','//test/1.png','/tmp/a.svg','/tmp/../1.jpg','/tmp/1.png','/tmp/2.jpg']) {
    equal((await f.request('media',{sessionId:'one',path})).ok,false);
  }
  equal(f.calls.filter(c=>c.route==='media').length,2);
  equal(f.output.filter(m=>m.mediaId).length,0);
});

test('running sessions and insights respect the configured WebUI base and date range',async()=>{
  const f=fake({
    sessions:()=>json({sessions:[{session_id:'a',title:'active',is_streaming:true}]}),
    insights:(_,url)=>json({query:Object.fromEntries(url.searchParams)}),
    'skills/usage':()=>json({total_invocations:12}),
  });
  await f.get('probe');
  equal((await f.get('list')).sessions[0].running,true);
  equal((await f.get('insights',{days:7})).query,{days:'7'});
  const dates={start:'2026-06-01',end:'2026-06-04'};
  equal((await f.get('insights',dates)).query,dates);
  equal((await f.get('skills')).total_invocations,12);
});

function frame(seq, type, data) {
  return (seq ? 'id: stream:' + seq + '\r\n' : '') +
    'event: ' + type + '\r\ndata: ' + JSON.stringify(data) + '\r\n\r\n';
}

function sse(text) {
  // Deliberately split CRLF delimiters, field names and Unicode characters.
  const body = new ReadableStream({
    start(controller) {
      for (const b of new TextEncoder().encode(text)) controller.enqueue(Uint8Array.of(b));
      controller.close();
    },
  });
  return new Response(body, {headers: {'Content-Type': 'text/event-stream; charset=utf-8'}});
}

test('probe is idempotent and requires a Hermes page and a valid auth response', async () => {
  const f = fake();
  const installed = f.page.HermesGo;
  vm.runInContext(bridge, f.page);
  assert.strictEqual(f.page.HermesGo, installed);
  equal((await f.request('new')).ok, false);
  equal(await f.get('probe'), {ready: true, login: false, version: '0.52.797',
    sessionId: 'one', activeProfile: 'default'});
  delete f.page.__HERMES_CONFIG__;
  equal((await f.get('probe')).ready, false);
  equal(f.calls.length, 1);
  const login = fake({'auth/status': () => json({auth_enabled: true, logged_in: false})}, {login: true});
  equal((await login.get('probe')).login, true);
  equal((await login.request('new')).login, true);
  const local = fake({'auth/status': () => json({auth_enabled: false, logged_in: false})});
  equal((await local.get('probe')).ready, true);
  const other = fake({'auth/status': () => json({})});
  equal((await other.request('probe')).ok, false);
});

test('rejects a different base origin and a subframe', async () => {
  const f = fake();
  f.page.document.baseURI = 'https://wrong.invalid/hermes/';
  equal((await f.request('probe')).ok, false);
  equal(f.calls.length, 0);
  delete f.page.HermesGo;
  f.page.top = {};
  vm.runInContext(bridge, f.page);
  equal(f.page.HermesGo, undefined);
});

test('list/new/load filter unsupported rows and preserve recent text and media hints', async () => {
  const row = {session_id: 'one', title: '项目'};
  const f = fake({
    sessions: () => json({active_profile: 'dev', sessions: [
      row, {session_id: 'two', archived: true}, {session_id: 'external', is_cli_session: true},
    ]}),
    'session/new': () => json({session: row}),
    session: () => json({session: {...row, active_stream_id: 'stream',
      _messages_truncated: true, profile: 'dev', pending_user_message: '继续',
      messages: [
        {role: 'system', content: 'private'},
        {role: 'user', content: 'private', _source: 'delegation_wakeup'},
        {role: 'tool', content: 'private'},
        {role: 'user', content: [{type: 'text', text: '查看'}, {type: 'image_url', url: 'private'}]},
        {role: 'assistant', content: [{type: 'thinking', text: 'private'}, {type: 'output_text', text: '好'}]},
        {role: 'user', attachments: ['private']},
        {role: 'user', content: '继续'},
      ]}}),
  });
  await f.get('probe');
  equal(await f.get('list'), {sessions: [{id: 'one', title: '项目'}], activeProfile: 'dev'});
  equal(await f.get('new'), {id: 'one', title: '项目'});
  const data = await f.get('load', turn);
  equal(data.id, 'one');
  equal(data.streamId, 'stream');
  equal(data.truncated, true);
  equal(data.messages.map(m => m.text), ['查看', '好', '［附件，请在 WebUI 查看］', '继续']);
  equal(f.calls[3].url.searchParams.get('msg_limit'), '100');
  assert.doesNotMatch(JSON.stringify(f.output), /private/);
});

test('model routes, provider catalogs, and cumulative counters survive the WebView bridge', async () => {
  const route = {model:'same',model_provider:'custom:one'};
  const row = {session_id:'one',...route,input_tokens:1200,output_tokens:345,cache_read_tokens:700,messages:[]};
  const f = fake({
    models: () => json({active_provider:'custom:one',groups:[{
      provider_id:'custom:one',models:[{id:'first'}], extra_models:[{id:'same'}],
    }]}),
    'models/live': () => json({models:[{id:'latest',label:'Latest'}]}),
    'session/new': () => json({session:row}),
    'session/update': () => json({session:row}),
    'chat/start': () => json({stream_id:'stream'}),
    session: () => json({session:row}),
  });
  await f.get('probe');
  equal((await f.get('models')).groups[0].extra_models[0].id,'same');
  equal((await f.get('live',{provider:'custom:one'})).models[0].id,'latest');
  equal(f.calls.at(-1).url.searchParams.get('provider'),'custom:one');
  await f.get('new',route);
  equal(JSON.parse(f.calls.at(-1).params.body),route);
  await f.get('setModel',{...turn,...route});
  equal(JSON.parse(f.calls.at(-1).params.body),{session_id:'one',...route});
  await f.get('send',{...send,...route});
  equal(JSON.parse(f.calls.at(-1).params.body).model_provider,'custom:one');
  const current = await f.get('load',turn);
  equal([current.model,current.input_tokens,current.output_tokens,current.cache_read_tokens],['same',1200,345,700]);
});

test('401 clears readiness, mismatched sessions and arbitrary ops are rejected', async () => {
  const f = fake({
    session: () => json({session: {session_id: 'other', messages: []}}),
    sessions: () => json({error: 'private'}, 401),
  });
  await f.get('probe');
  equal((await f.request('load', turn)).ok, false);
  equal((await f.request('constructor')).ok, false);
  equal((await f.request('list')).login, true);
  equal((await f.request('new')).ok, false);
  equal(f.calls.length, 3);
  assert.doesNotMatch(JSON.stringify(f.output), /private/);
});

test('one explicit send uses the pinned page CSRF code, subpath and idempotency key', async () => {
  const f = fake({'chat/start': () => json({session_id: 'one', stream_id: 'stream'})});
  await f.get('probe');
  equal(await f.get('send', send), {streamId: 'stream'});
  const {url, params} = f.calls[1];
  equal(url.href, 'https://example.invalid/hermes/api/chat/start');
  equal(params.method, 'POST');
  equal(params.credentials, 'same-origin');
  equal(params.headers.get('X-Hermes-CSRF-Token'), 'page-local-placeholder');
  equal(params.headers.get('Idempotency-Key'), send.key);
  equal(JSON.parse(params.body), {
    session_id: 'one', message: send.text, goal_continuation_id: '',
  });
  assert.doesNotMatch(JSON.stringify(f.output), /page-local-placeholder/);
  equal((await f.request('send', {...send, key: 'not valid'})).ok, false);
  equal(f.calls.length, 2);
});

test('ambiguous admission and 409 are not retried and never expose server diagnostics', async () => {
  for (const failed of [() => {throw new Error('private');}, () => json({error: 'private'}, 409)]) {
    const f = fake({'chat/start': failed});
    await f.get('probe');
    equal((await f.request('send', send)).ok, false);
    await next();
    equal(f.calls.map(c => c.route), ['auth/status', 'chat/start']);
    assert.doesNotMatch(JSON.stringify(f.output), /private/);
  }
});

test('the HTTP timeout is reported once without disclosing the request', async () => {
  const f = fake({'chat/start': ({signal}) => new Promise((_, reject) => {
    signal.addEventListener('abort', () => reject(new Error('private')));
  })});
  await f.get('probe');
  f.page.setTimeout = cb => setTimeout(cb, 0);
  const failure = await f.request('send', send);
  equal(failure.timeout, true);
  equal(failure.ok, false);
  equal(f.calls.map(c => c.route), ['auth/status', 'chat/start']);
  assert.doesNotMatch(JSON.stringify(f.output), /private/);
});

test('open uses exact WebUI session and skips unsaved work or superseded navigation', async () => {
  const f = fake();
  await f.get('probe');
  const args = {sessionId: 'two'};
  equal(await f.get('open', args), {opened: false});
  let count = 0;
  f.page.loadSession = async (sid, opts) => {
    if (opts.force && opts.skipLineageResolve) f.page.S.session.session_id = sid;
    count++;
  };
  f.field.value = '草稿';
  equal(await f.get('open', args), {opened: false});
  f.field.value = '';
  equal(await f.get('open', args), {opened: true});
  equal((await f.get('probe')).sessionId, 'two');
  equal(count, 1);
  f.page.loadSession = async () => {f.page.S.session.session_id = 'other';};
  equal((await f.get('open', args)).opened, false);
});

test('UTF-8 SSE chunks, approval and a compressed done are delivered once', async () => {
  const f = fake({'chat/stream': () => sse(': heartbeat\r\n\r\n' +
    frame(1, 'token', {text: '你😊'}) + frame(1, 'token', {text: '你😊'}) +
    frame(2, 'approval', {command: 'private'}) + frame(3, 'token', {text: '好'}) +
    frame(4, 'done', {session: {session_id: 'new', messages: []}}) + frame(5, 'stream_end', {}))});
  await f.get('probe');
  await f.get('watch', turn);
  const end = await f.terminal();
  equal(end.sessionId, 'new');
  assert.ok(f.events().every(event => event.watchId === '2'));
  equal(f.events().map(m => m.event), ['delta', 'status', 'delta', 'done']);
  equal(f.events().filter(m => m.event === 'delta').map(m => m.text).join(''), '你😊好');
  equal(f.calls[1].url.searchParams.get('replay'), '1');
  assert.doesNotMatch(JSON.stringify(f.output), /private/);
});

test('disconnect resumes from its own cursor without repeating earlier text', async () => {
  let counter = 0;
  const f = fake({
    'chat/stream': () => sse(frame(1, 'token', {text: '前'}) +
      (++counter === 1 ? '' : frame(2, 'token', {text: '后'}) + frame(3, 'stream_end', {}))),
    'session/status': () => json({session_id: 'one', active_stream_id: 'stream'}),
  });
  await f.get('probe');
  await f.get('watch', turn);
  equal((await f.terminal()).event, 'done');
  equal(f.events().filter(m => m.event === 'delta').map(m => m.text).join(''), '前后');
  equal(f.calls[3].url.searchParams.get('after_event_id'), 'stream:1');
  equal(f.calls[3].url.searchParams.get('after_seq'), '1');
  equal(f.calls.some(c => c.params.method === 'POST'), false);
});

test('after a lost connection, settlement on the server triggers a snapshot reload', async () => {
  const f = fake({
    'chat/stream': () => sse(frame(null, 'token', {text: 'partial'})),
    'session/status': () => json({session_id: 'one', active_stream_id: null}),
  });
  await f.get('probe');
  await f.get('watch', turn);
  equal((await f.terminal()).event, 'done');
  equal(f.calls.map(c => c.route), ['auth/status', 'chat/stream', 'session/status']);
});

test('stream auth, server errors and cancellation resolve to one terminal event', async () => {
  for (const [response, expected, login] of [
    [() => json({}, 401), 'error', true],
    [() => sse(frame(4, 'apperror', {message: 'private'})), 'error', false],
    [() => sse(frame(5, 'cancel', {})), 'done', false],
  ]) {
    const f = fake({'chat/stream': response});
    await f.get('probe');
    await f.get('watch', turn);
    const end = await f.terminal();
    equal(end.event, expected);
    equal(Boolean(end.login), login);
    equal(f.events().length, 1);
    assert.doesNotMatch(JSON.stringify(f.output), /private/);
  }
});

test('unwatch and a stale listener only detach, explicit stop alone cancels', async () => {
  let release;
  const f = fake({
    'chat/stream': () => new Promise(resolve => {release = resolve;}),
    'chat/cancel': () => json({cancelled: true, stream_id: 'stream'}),
  });
  await f.get('probe');
  await f.get('watch', turn);
  const stale = release;
  await f.get('unwatch', turn);
  const newWatch = await f.request('watch', turn);
  stale(sse(frame(1, 'token', {text: 'stale'})));
  await next();
  equal(f.events().length, 0);
  equal((await f.request('stop', {...turn, sessionId: 'wrong'})).ok, false);
  equal(await f.get('stop', turn), {cancelled: true});
  equal(f.calls.filter(c => c.route === 'chat/cancel').length, 1);
  release(sse(frame(1, 'cancel', {})));
  const terminal = await f.terminal();
  equal(terminal.event, 'done');
  equal(terminal.watchId, newWatch.id);
});

test('a late 401 from a detached stream cannot sign out the current page', async () => {
  let release;
  const f = fake({
    'chat/stream': () => new Promise(resolve => {release = resolve;}),
    sessions: () => json({sessions: []}),
  });
  await f.get('probe');
  await f.get('watch', turn);
  await f.get('unwatch', turn);
  release(json({}, 401));
  await next();
  equal(f.events().length, 0);
  equal((await f.get('list')).sessions, []);
});

test('a buffered journal burst produces one text update before the done fence', async () => {
  let text = '';
  for (let i = 1; i <= 500; i++) text += frame(i, 'token', {text: 'x'});
  const f = fake({
    'chat/stream': () => new Response(text + frame(501, 'done', {}), {
      headers: {'Content-Type': 'text/event-stream'},
    }),
  });
  await f.get('probe');
  await f.get('watch', turn);
  await f.terminal();
  equal(f.events().map(m => m.event), ['delta', 'done']);
  equal(f.events()[0].text, 'x'.repeat(500));
});
