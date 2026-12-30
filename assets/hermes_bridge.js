// Android runs this asset in the user's top-level Hermes WebUI page.
// The page owns authentication, cookies and same-origin CSRF handling.
// Expose a small set of actions, never arbitrary URLs or raw API responses.
(() => {
  'use strict';
  if (window !== window.top || window.HermesGo) return;

  let active = null;
  let ready = false;
  let opening = false;
  const post = data => window.HermesGoChannel.postMessage(JSON.stringify(data));
  const present = v => typeof v === 'string' && v.trim().length > 0;
  const state = () => typeof S === 'object' && S ? S : null;
  const pageSession = () => state()?.session?.session_id || null;
  const onLogin = () => Boolean(document.getElementById('login-form'));
  const isApp = () => Boolean(window.__HERMES_CONFIG__ && document.getElementById('msg'));

  class Failure extends Error {
    constructor(message, login = false) {
      super(message);
      this.login = login;
    }
  }

  const signedOut = () => new Failure('登录已过期，请在 WebUI 重新登录。', true);
  const invalid = () => new Failure('服务返回的数据格式不受支持，请打开 WebUI 查看。');
  function identifier(value) {
    if (!present(value)) throw new Failure('缺少会话或回复标识。');
    return value;
  }

  function endpoint(route, query) {
    // Hermes sets <base> on deep links; preserve the reverse proxy's path prefix.
    const url = new URL('api/' + route, document.baseURI);
    if (url.origin !== location.origin || !/^https?:$/.test(url.protocol)) {
      throw new Failure('页面与服务地址不一致，请检查 WebUI 入口。');
    }
    for (const [name, value] of Object.entries(query || {})) {
      url.searchParams.set(name, value);
    }
    return url.href;
  }

  function checkResponse(res) {
    if (res.status === 401) throw signedOut();
    if (res.status === 403) throw new Failure('服务器拒绝了当前操作，请检查登录与权限。');
    if (res.status === 409) throw new Failure('会话或任务状态已改变，请先刷新会话。');
    if (res.status === 404) throw new Failure('未找到会话或接口，请检查 WebUI 版本和地址。');
    if (!res.ok) throw new Failure('WebUI 请求失败（HTTP ' + res.status + '）。');
  }

  const options = {
    credentials: 'same-origin', mode: 'same-origin', redirect: 'error', cache: 'no-store',
  };

  // Do not pass large images through a single JS channel frame.
  async function readImage(res, id) {
    const limit = 12 * 1024 * 1024;
    const type = res.headers.get('Content-Type')?.split(';')[0].trim().toLowerCase();
    if (!['image/png','image/jpeg','image/gif','image/webp','image/bmp','audio/mp4','audio/x-m4a','video/mp4','application/octet-stream'].includes(type)
      || Number(res.headers.get('Content-Length')) > limit || !res.body) {
      await res.body?.cancel();
      throw invalid();
    }
    const reader = res.body.getReader();
    let length = 0;
    try {
      for (;;) {
        const {value, done} = await reader.read();
        if (done) break;
        length += value.length;
        if (length > limit) throw invalid();
        for (let i=0; i<value.length; i+=32768) {
          post({mediaId:id, part:btoa(String.fromCharCode(...value.subarray(i,i+32768)))});
        }
      }
      if (!length) throw invalid();
      return {length};
    } finally {
      await reader.cancel().catch(()=>{});
    }
  }

  async function api(route, {query, body, key, mediaId} = {}) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), (route==="transcribe"||route==="upload")?120000:18000);
    try {
      const params = {...options, signal: controller.signal};
      if(route==='transcribe'||route==='upload'){
        const form=new FormData();
        const upload=route==='upload';
        if(upload) form.append('session_id',body.sessionId);
        const raw=atob(body.audio), bytes=new Uint8Array(raw.length);
        for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);
        form.append('file',new Blob([bytes],{type:upload?'application/octet-stream':'audio/mp4'}),upload?body.name:'voice.m4a');
        params.method='POST';
        params.body=form;
      } else if (body) {
        // Do not call WebUI's retrying api() helper. Each send is an explicit
        // intent, including on older WebUI releases that ignore Idempotency-Key.
        params.method = 'POST';
        params.headers = {'Content-Type': 'application/json'};
        if (key) params.headers['Idempotency-Key'] = key;
        params.body = JSON.stringify(body);
      }
      const res = await window.fetch(endpoint(route, query), params);
      checkResponse(res);
      if (route === 'media'||route==='file/raw') return await readImage(res, mediaId);
      if (!res.headers.get('Content-Type')?.includes('application/json')) throw invalid();
      const payload = await res.json();
      if (!payload || typeof payload !== 'object' || payload.error) throw invalid();
      return payload;
    } catch (err) {
      if (err instanceof Failure) throw err;
      if (controller.signal.aborted) {
        const failure = new Failure('WebUI 请求超时。');
        failure.timeout = true;
        throw failure;
      }
      throw new Failure(route === 'chat/start'
        ? '无法确认消息是否已发送，请先刷新会话，避免重复发送。'
        : '未收到 WebUI 的有效响应，请检查网络与服务地址。');
    } finally {
      clearTimeout(timeout);
    }
  }

  async function probe() {
    const info = {ready: false, login: false, version: '', sessionId: null, activeProfile: null};
    if (!isApp() && !onLogin()) return info;
    const auth = await api('auth/status');
    if (typeof auth.auth_enabled !== 'boolean' || typeof auth.logged_in !== 'boolean') {
      throw invalid();
    }
    info.login = onLogin() || (auth.auth_enabled && !auth.logged_in);
    info.ready = !info.login && isApp();
    if (info.ready) {
      const version = window.__HERMES_WEBUI_BUNDLE_VERSION__;
      info.version = present(version) ? version : '';
      info.sessionId = pageSession();
      info.activeProfile = state()?.activeProfile || null;
    }
    return info;
  }

  function summary(row) {
    if (!present(row?.session_id)) throw invalid();
    const title = [row.display_title, row.title].find(present);
    return {id: row.session_id, title: title || '新对话'};
  }

  function messageText(row) {
    if (present(row.content)) return row.content;
    if (Array.isArray(row.content)) {
      const parts = row.content.map(part => {
        if (typeof part === 'string') return part;
        if (!['text', 'input_text', 'output_text'].includes(part?.type)) return '';
        return present(part.text) ? part.text : present(part.content) ? part.content : '';
      }).join('');
      if (present(parts)) return parts;
    }
    return row._anchor_activity_scene?.final_answer || '';
  }

  function transcript(session) {
    if (!Array.isArray(session.messages)) throw invalid();
    const rows = session.messages.slice();
    // Use WebUI's active-turn identity matcher when available. Older releases
    // may store only pending_user_message until the answer is persisted.
    if (session.active_stream_id && present(session.pending_user_message)
        && session.pending_user_source !== 'delegation_wakeup') {
      if (typeof getPendingSessionMessage === 'function') {
        const pending = getPendingSessionMessage(session, rows);
        if (pending) rows.push(pending);
      } else {
        const last = rows[rows.length - 1];
        if (last?.role !== 'user' || messageText(last) !== session.pending_user_message) {
          rows.push({role: 'user', content: session.pending_user_message});
        }
      }
    }
    const messages = [];
    let turn;
    for (const row of rows) {
      if (turn && row?.role === "assistant" && Array.isArray(row.tool_calls)) {
        for (const call of row.tool_calls.slice(0,80)) if (call?.function?.name) (turn.steps ??= []).push({id:call.id,name:call.function.name,args:call.function.arguments});
      }
      if (row?.role === "tool" && row.tool_call_id) {
        const step = turn?.steps?.find(s=>s.id===row.tool_call_id);
        if(step) Object.assign(step,{done:true,is_error:row.is_error,output:messageText(row).slice(0,3000)});
      }
      if (!['user', 'assistant'].includes(row?.role)
          || row._source === 'delegation_wakeup' || row.recovery_control) continue;
      if (typeof _messageIsRenderable === 'function' && !_messageIsRenderable(row)) continue;
      const text = messageText(row);
      if (present(text)) messages.push({role: row.role, text,
        ...(row._media_snapshots && typeof row._media_snapshots === 'object'
          ? {snapshots:row._media_snapshots} : {})});
      else if (row.attachments?.length) messages.push({role: row.role, text: '［附件，请在 WebUI 查看］'});
      if(row.role === 'user'){
        turn=messages[messages.length-1]?.role==='user'?messages[messages.length-1]:null;
        if(turn && Array.isArray(row.attachments))turn.files=row.attachments.filter(n=>typeof n==='string' && /^[^/\\\x00-\x1f]{1,230}\.[a-zA-Z0-9]{1,12}$/.test(n)).slice(0,20);
      }
    }
    return messages;
  }

  async function open(sessionId) {
    // Avoid disturbing existing drafts, editor contents or an in-flight switch.
    if (!present(sessionId) || !state() || opening || typeof loadSession !== 'function'
        || (typeof _loadingSessionId !== 'undefined' && _loadingSessionId)
        || (typeof _previewHasUnsavedEdits === 'function' && _previewHasUnsavedEdits())
        || state().pendingFiles?.length || document.getElementById('msg')?.value) {
      return {opened: false};
    }
    opening = true;
    try {
      await loadSession(sessionId, {force: true, skipLineageResolve: true, keepStaleUntilLoaded: true});
      return {opened: pageSession() === sessionId};
    } catch (_) {
      return {opened: false};
    } finally {
      opening = false;
    }
  }

  function unwatch() {
    // Detaching a viewer must NEVER cancel the server-side agent turn.
    const watch = active;
    active = null;
    watch?.abort?.();
  }

  function notify(watch, event, text, extra) {
    if (watch !== active) return;
    // Coalesce adjacent deltas from a buffered/replayed chunk. One platform
    // message per token can stall rendering when a large journal reattaches.
    if (event === 'delta') {
      watch.pendingText += text;
      if (!watch.flush) watch.flush = setTimeout(() => flush(watch), 24);
      return;
    }
    flush(watch);
    if (event === 'done' || event === 'error') unwatch();
    post({event, watchId: watch.id, streamId: watch.streamId, sessionId: watch.sessionId, text, ...extra});
  }

  function flush(watch) {
    if (watch.flush) clearTimeout(watch.flush);
    watch.flush = null;
    if (!watch.pendingText || active !== watch) return;
    post({event: 'delta', watchId: watch.id, streamId: watch.streamId, sessionId: watch.sessionId, text: watch.pendingText});
    watch.pendingText = '';
  }

  function consume(watch, frame) {
    if (active !== watch) return;
    const {type, id, data} = frame;
    if (!data.length) return;
    const payload = JSON.parse(data.join('\n'));
    if (payload.stream_id && payload.stream_id !== watch.streamId) return;
    if (id) {
      const prefix = watch.streamId + ':';
      if (id.startsWith(prefix)) {
        const seq = Number(id.slice(prefix.length));
        if (Number.isSafeInteger(seq) && seq > 0) {
          if (seq <= watch.seq) return;
          watch.seq = seq;
          watch.cursor = id;
        }
      }
    }
    if (type === 'token' && typeof payload.text === 'string') {
      // If an older relay emits unnumbered tokens, a reconnect must settle
      // from the server transcript rather than replaying an unknown prefix.
      if (!id || watch.cursor !== id) watch.unnumbered = true;
      watch.thinking=false;
      notify(watch, 'delta', payload.text);
    } else if (type === 'approval' || type === 'clarify') {
      notify(watch, 'status', type === 'approval' ? '请在 WebUI 确认操作' : '请在 WebUI 回答追问');
    } else if (type === 'reasoning') {
      if (!watch.thinking) notify(watch,'status','正在思考…');
      watch.thinking = true;
    } else if (type === 'tool' || type === 'tool_complete' || type === 'reasoning_summary') {
      watch.thinking = false;
      notify(watch,'activity',JSON.stringify({name:payload.name,args:payload.args,preview:payload.preview,duration:payload.duration,is_error:payload.is_error,id:payload.tool_call_id,done:type!=='tool',summary:type==='reasoning_summary'?payload.text:null}));
    } else if (type === 'apperror' || type === 'error') {
      notify(watch, 'error', '本次回复发生错误，请打开 WebUI 查看详情。');
    } else if (type === 'done' || type === 'cancel' || type === 'stream_end') {
      // A compressed session may now have a new id. Flutter reloads this
      // server transcript instead of appending a duplicate answer from done.
      const nextId = payload.session?.session_id;
      notify(watch, 'done', '', {sessionId: present(nextId) ? nextId : watch.sessionId});
    }
  }

  async function readStream(watch) {
    const controller = new AbortController();
    watch.abort = () => controller.abort();
    let timeout;
    const armTimeout = () => {
      clearTimeout(timeout);
      timeout = setTimeout(watch.abort, 90000);
    };
    armTimeout();
    try {
      const query = {stream_id: watch.streamId, replay: '1', after_seq: String(watch.seq)};
      if (watch.cursor) query.after_event_id = watch.cursor;
      const res = await window.fetch(endpoint('chat/stream', query), {
        ...options, headers: {Accept: 'text/event-stream'}, signal: controller.signal,
      });
      checkResponse(res);
      if (!res.headers.get('Content-Type')?.includes('text/event-stream') || !res.body) {
        throw invalid();
      }
      // Read an SSE stream explicitly to handle HTTP 401, disable automatic
      // browser reconnection and distinguish frame-local IDs from sticky IDs.
      const decoder = new TextDecoder();
      const reader = res.body.getReader();
      let partial = '';
      let frame = {data: []};
      while (active === watch) {
        const {done, value} = await reader.read();
        if (done || active !== watch) return;
        armTimeout();
        const lines = (partial + decoder.decode(value, {stream: true})).split('\n');
        partial = lines.pop();
        for (const raw of lines) {
          const line = raw.replace(/\r$/, '');
          if (!line) {
            consume(watch, frame);
            if (watch !== active) return;
            frame = {data: []};
          } else if (line.startsWith('event:')) frame.type = line.slice(6).trim();
          else if (line.startsWith('id:')) frame.id = line.slice(3).trim();
          else if (line.startsWith('data:')) frame.data.push(line.slice(5).trimStart());
        }
      }
    } finally {
      clearTimeout(timeout);
      controller.abort();
    }
  }

  async function observe(watch) {
    const delays = [1000, 2500, 5000, 10000];
    let failures = 0;
    while (active === watch) {
      const previousSeq = watch.seq;
      try {
        if (failures) {
          const status = await api('session/status', {query: {session_id: watch.sessionId}});
          if (watch !== active) return;
          if (status.session_id !== watch.sessionId) throw invalid();
          if (status.active_stream_id !== watch.streamId) {
            notify(watch, 'done', '');
            return;
          }
        }
        if (!watch.unnumbered) await readStream(watch);
      } catch (err) {
        if (watch !== active) return;
        if (err instanceof Failure && err.login) {
          ready = false;
          notify(watch, 'error', err.message, {login: true});
          return;
        }
      }
      if (active !== watch) return;
      if (watch.seq > previousSeq) failures = 0;
      if (failures >= delays.length) {
        notify(watch, 'error', '连接中断，任务可能仍在执行。请刷新会话查看结果。');
        return;
      }
      notify(watch, 'status', '正在恢复连接…');
      await new Promise(resolve => setTimeout(resolve, delays[failures++]));
    }
  }

  const route = row => present(row.model)
    ? {model: row.model, model_provider: present(row.model_provider) ? row.model_provider : null}
    : {};
  function details(session) {
    const data = route(session);
    for (const name of ['input_tokens','output_tokens','total_tokens','cache_read_tokens','cache_write_tokens']) {
      if (['number', 'string'].includes(typeof session[name])) data[name] = session[name];
    }
    return data;
  }
  const choices = rows => Array.isArray(rows) ? rows.flatMap(m =>
    present(m) ? [m] : present(m?.id) ? [{id:m.id, label:present(m.label) ? m.label : m.id}] : []) : [];

  async function perform(op, args, id) {
    if (op === 'probe') {
      const info = await probe();
      ready = info.ready;
      if (!ready) unwatch();
      return info;
    }
    if (op === 'unwatch') {
      if (!args.streamId || args.streamId === active?.streamId) unwatch();
      return {};
    }
    if (onLogin()) throw signedOut();
    if (!ready || !isApp()) throw new Failure('请先连接 Hermes WebUI。');
    switch (op) {
      case 'voiceCapability': return api('transcribe/capability');
      case 'upload': return api('upload',{body:args});
      case 'transcribe': return api('transcribe',{body:args});
      case 'insights': {
        const query = Number.isInteger(args.days)
          ? {days:String(args.days)} : {start:identifier(args.start), end:identifier(args.end)};
        return api('insights',{query});
      }
      case 'skills':
        return api('skills/usage');
      case 'media': {
        const path = identifier(args.path);
        if(args.voice===true && /^go-voice-[0-9]+-[0-9]+\.m4a$/.test(path)) return api('file/raw',{query:{path,session_id:identifier(args.sessionId)},mediaId:id});
        if (path.length>4096 || !/^(?:\/(?!\/)|[a-z]:[\\/])/i.test(path)
          || /[\x00-\x1f\x7f]|[\\/]\.\.([\\/]|$)/.test(path)
          || !/\.(png|jpe?g|gif|webp|bmp)$/i.test(path)) throw invalid();
        const query = {path, session_id:identifier(args.sessionId)};
        if (/^[a-f0-9]{64}$/.test(args.snap)) query.snap=args.snap;
        return api('media', {query, mediaId:id});
      }
      case 'models': {
        const data = await api('models');
        const groups = Array.isArray(data.groups) ? data.groups.filter(Boolean).map(g => ({
          provider: g.provider, provider_id: g.provider_id,
          models: choices(g.models), extra_models: choices(g.extra_models),
        })) : [];
        const badges = Object.fromEntries(Object.entries(data.configured_model_badges || {})
          .map(([name,b]) => [name,{provider:b?.provider}]));
        return {groups, active_provider:data.active_provider, default_model:data.default_model,
          configured_model_badges:badges};
      }
      case 'live': {
        const data = await api('models/live', {query:{provider:identifier(args.provider)}});
        return {models:choices(data.models)};
      }
      case 'setModel': {
        const sessionId = identifier(args.sessionId);
        if (!present(args.model)) throw invalid();
        const {session} = await api('session/update', {body:{session_id:sessionId,...route(args)}});
        if (session?.session_id !== sessionId) throw invalid();
        return {...summary(session),...details(session)};
      }
      case 'list': {
        const data = await api('sessions', {query: {sidebar_source: 'webui', exclude_hidden: '1'}});
        if (!Array.isArray(data.sessions)) throw invalid();
        const sessions = data.sessions
          .filter(s => present(s?.session_id) && !s.archived && !s.hidden && !s.is_cli_session)
          .map(s => (s.is_streaming ?? present(s.active_stream_id))
            ? {...summary(s), running:true} : summary(s));
        return {sessions, activeProfile: data.active_profile || null};
      }
      case 'new': {
        const data = await api('session/new', {body: route(args)});
        return {...summary(data.session), ...details(data.session)};
      }
      case 'load': {
        const sessionId = identifier(args.sessionId);
        const {session} = await api('session', {query: {
          session_id: sessionId, messages: '1', resolve_model: '0', msg_limit: '100',
        }});
        if (session?.session_id !== sessionId) throw invalid();
        return {
          ...summary(session), ...details(session), messages: transcript(session),
          streamId: present(session.active_stream_id) ? session.active_stream_id : null,
          truncated: Boolean(session._messages_truncated),
          readOnly: Boolean(session.read_only || session.chat_read_only_reason),
          activeProfile: session.profile || null,
        };
      }
      case 'open':
        return open(args.sessionId);
      case 'send': {
        const sessionId = identifier(args.sessionId);
        if (!present(args.text) || typeof args.key !== 'string' || !/^[!-~]{1,200}$/.test(args.key)) {
          throw new Failure('缺少消息内容或有效的发送标识。');
        }
        // Omitted model, provider, workspace and profile follow the stored
        // session, never a potentially different tab's current selections.
        const data = await api('chat/start', {key: args.key, body: {
          session_id: sessionId, message: args.text, goal_continuation_id: '', ...route(args),
          ...(Array.isArray(args.attachments)?{attachments:args.attachments}:{}),
        }});
        if (!present(data.stream_id) || (data.session_id && data.session_id !== sessionId)) throw invalid();
        return {streamId: data.stream_id};
      }
      case 'watch': {
        const sessionId = identifier(args.sessionId);
        const streamId = identifier(args.streamId);
        unwatch();
        // Reattaching to the same stream after navigation gets a fresh watch
        // id. The host ignores buffered events from the previous document.
        active = {id, sessionId, streamId, seq: 0, cursor: '', unnumbered: false, pendingText: ''};
        void observe(active);
        return {};
      }
      case 'stop': {
        const streamId = identifier(args.streamId);
        if (active && (streamId !== active.streamId || args.sessionId !== active.sessionId)) {
          throw new Failure('当前会话已切换，无法停止先前的回复。');
        }
        const data = await api('chat/cancel', {query: {stream_id: streamId}});
        if (typeof data.cancelled !== 'boolean' || (data.stream_id && data.stream_id !== streamId)) throw invalid();
        return {cancelled: data.cancelled};
      }
      default:
        throw new Failure('当前版本不支持此操作。');
    }
  }

  window.HermesGo = Object.freeze({
    async request({id, op, args = {}}) {
      try {
        const data = await perform(op, args || {}, id);
        post({id, ok: true, data});
      } catch (err) {
        const failure = err instanceof Failure ? err : invalid();
        if (failure.login || op === 'probe') {
          ready = false;
          unwatch();
        }
        post({id, ok: false, error: failure.message, login: failure.login, timeout: failure.timeout});
      }
    },
  });
})();
