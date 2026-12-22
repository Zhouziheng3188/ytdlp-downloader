/* ===== yt-dlp 下载台 · 前端 ===== */

const $ = (s) => document.querySelector(s);
const $$ = (s) => Array.from(document.querySelectorAll(s));

const state = {
  settings: {},
  info: null,          // 最近一次解析成功的视频信息
  jobs: [],
  selectedJob: null,
  parsing: false,
};

/* ---------------- 网络 ---------------- */
async function api(path, body) {
  const opt = body
    ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }
    : {};
  const r = await fetch(path, opt);
  return r.json();
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function waitTask(id, onTick) {
  for (let i = 0; i < 900; i++) {
    const t = await api('/api/task/' + id);
    if (onTick) onTick(t);
    if (t.status !== 'running') return t;
    await sleep(400);
  }
  return { ok: false, status: 'error', error: '超时' };
}

/* ---------------- 提示 ---------------- */
let toastTimer;
function toast(msg, isErr) {
  const el = $('#toast');
  el.textContent = msg;
  el.className = 'toast show' + (isErr ? ' err' : '');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (el.className = 'toast'), 2600);
}

/* ---------------- 初始化 ---------------- */
async function init() {
  bindEvents();
  try {
    const s = await api('/api/ping');
    $('#badgeYtdlp').textContent = 'yt-dlp ' + s.ytdlp;
    $('#badgeYtdlp').className = 'badge ok';
    const ff = $('#badgeFfmpeg');
    if (s.ffmpeg) { ff.textContent = 'ffmpeg 就绪'; ff.className = 'badge ok'; }
    else { ff.textContent = 'ffmpeg 缺失'; ff.className = 'badge bad'; }

    const dn = $('#badgeDeno');
    if (dn) {
      if (s.deno) { dn.textContent = 'deno ' + s.deno; dn.className = 'badge ok'; }
      else { dn.textContent = 'deno 缺失'; dn.className = 'badge bad'; dn.title = '双击「更新依赖.bat」可自动补上'; }
    }
    state.cookiesFile = s.cookiesFile || '';
    state.cookiesReady = !!s.cookiesReady;
    state.cookiesList = s.cookiesList || [];

    state.settings = s.settings || {};
    state.proxyActive = s.proxyActive || '';
    state.proxySystem = s.proxySystem || '';
    applySettings(state.settings);
  } catch (e) {
    toast('无法连接本地服务', true);
  }
  pollJobs();
  setInterval(pollJobs, 1000);
}

function applySettings(s) {
  $('#outDir').value = s.outDir || '';
  setMode(s.mode || 'video');
  selectChip('#qualityChips', 'data-q', s.quality || '1080');
  selectChip('#audioChips', 'data-a', s.audioFormat || 'mp3');
  $('#selSubs').value = s.subs || 'none';
  $('#chkEmbedSubs').checked = s.embedSubs !== false;
  $('#chkEmbedThumb').checked = !!s.embedThumb;
  $('#chkEmbedMeta').checked = s.embedMeta !== false;
  $('#chkPlaylist').checked = !!s.playlist;
  $('#selBrowser').value = s.browser || 'none';

  const px = s.proxy || 'auto';
  if (px === 'auto' || px === 'none') {
    $('#selProxy').value = px;
    $('#proxy').value = '';
  } else {
    $('#selProxy').value = 'custom';
    $('#proxy').value = px;
  }
  syncProxyUi();
  syncCookieUi();
}

function syncCookieUi() {
  const v = $('#selBrowser').value;
  const isFile = v === 'file';
  $('#rowCookiesPath').classList.toggle('hidden', !isFile);
  $('#cookieHint').textContent = isFile ? '程序会自动合并 cookies 文件夹里所有 txt（YouTube、B 站可分开存）' : '需要登录或会员画质时选择';
  if (!isFile) return;
  const p = state.cookiesFile || 'cookies\\cookies.txt';
  const list = (state.cookiesList || []).join(' + ');
  $('#cookiesPath').textContent = state.cookiesReady
    ? '已找到：' + (list || p)
    : '还没找到 ' + p + '（把浏览器导出的 cookies.txt 放进去即可）';
}

// 合集勾选 → 同步到「合集下载范围」输入框
function syncPlItems() {
  const sel = Array.from(state.plSelected || []).sort((a, b) => a - b);
  $('#items').value = sel.length ? sel.join(',') : '';
  $('#vAvail').textContent = sel.length
    ? '已勾选 ' + sel.length + ' 集，只会下载这些（也可在「合集下载范围」里手改，如 1-3,7）'
    : '可整批下载，也可点条目勾选只下其中几集';
}

// 「合集下载范围」手填 → 反向高亮目录条目
function syncPlFromItems() {
  const raw = $('#items').value.trim();
  const set = new Set();
  if (raw) {
    raw.split(',').forEach((seg) => {
      const p = seg.trim();
      const m = p.match(/^(\d+)\s*-\s*(\d+)$/);
      if (m) { const a = +m[1], b = +m[2]; for (let i = a; i <= b && i - a < 500; i++) set.add(i); }
      else if (/^\d+$/.test(p)) set.add(+p);
    });
  }
  state.plSelected = set;
  $$('#plList li.pl-item').forEach((li) => li.classList.toggle('sel', set.has(Number(li.dataset.i))));
}

function syncProxyUi() {
  const v = $('#selProxy').value;
  $('#rowProxyCustom').classList.toggle('hidden', v !== 'custom');
  const sys = state.proxySystem;
  const act = state.proxyActive;
  let hint = '';
  if (v === 'auto') hint = act ? '当前生效：' + act : (sys ? '' : '系统未开代理，将直连');
  else if (v === 'none') hint = '直连（YouTube 等站点可能连不上）';
  else hint = '填 http://127.0.0.1:7890 这类地址';
  $('#proxyHint').textContent = hint;
}

function proxyValue() {
  const v = $('#selProxy').value;
  if (v === 'custom') return $('#proxy').value.trim() || 'auto';
  return v;
}

function saveSettings() {
  const s = {
    outDir: $('#outDir').value.trim(),
    mode: currentMode(),
    quality: activeChip('#qualityChips', 'data-q') || '1080',
    audioFormat: activeChip('#audioChips', 'data-a') || 'mp3',
    subs: $('#selSubs').value,
    embedSubs: $('#chkEmbedSubs').checked,
    embedThumb: $('#chkEmbedThumb').checked,
    embedMeta: $('#chkEmbedMeta').checked,
    playlist: $('#chkPlaylist').checked,
    browser: $('#selBrowser').value,
    proxy: proxyValue(),
  };
  state.settings = { ...state.settings, ...s };
  api('/api/settings', s);
}

/* ---------------- 控件辅助 ---------------- */
function selectChip(sel, attr, val) {
  $$(sel + ' button').forEach((b) => b.classList.toggle('active', b.getAttribute(attr) === String(val)));
}
function activeChip(sel, attr) {
  const b = $(sel + ' button.active');
  return b ? b.getAttribute(attr) : null;
}
function currentMode() {
  const b = $('#segMode button.active');
  return b ? b.dataset.mode : 'video';
}
function setMode(mode) {
  $$('#segMode button').forEach((b) => b.classList.toggle('active', b.dataset.mode === mode));
  $('#fieldQuality').classList.toggle('hidden', mode === 'audio');
  $('#fieldAudio').classList.toggle('hidden', mode !== 'audio');
}

/* ---------------- 事件 ---------------- */
function bindEvents() {
  $('#btnParse').onclick = () => doParse();
  $('#url').addEventListener('keydown', (e) => { if (e.key === 'Enter') doParse(); });

  $$('#urlTabs button').forEach((b) => (b.onclick = () => switchTab(b.dataset.tab)));
  $('#btnBatch').onclick = startBatch;
  $('#batchUrls').addEventListener('input', () => {
    const n = collectUrls($('#batchUrls').value).length;
    $('#batchCount').textContent = n ? '识别到 ' + n + ' 条链接' : '';
  });

  $('#btnPlToggle').onclick = () => {
    const list = $('#plList');
    const hidden = list.classList.toggle('hidden');
    const n = (state.info && state.info.entryCount) || 0;
    $('#btnPlToggle').textContent = (hidden ? '展开合集目录' : '收起合集目录') + '（' + n + ' 个）';
  };

  $('#btnPaste').onclick = async () => {
    try {
      const t = await navigator.clipboard.readText();
      if (t) { $('#url').value = t.trim(); doParse(); }
      else toast('剪贴板是空的', true);
    } catch { toast('读取剪贴板被拒绝，请手动粘贴', true); }
  };

  $$('#segMode button').forEach((b) => (b.onclick = () => { setMode(b.dataset.mode); saveSettings(); }));

  $$('#qualityChips button').forEach((b) => (b.onclick = () => {
    selectChip('#qualityChips', 'data-q', b.dataset.q); saveSettings();
  }));
  $$('#audioChips button').forEach((b) => (b.onclick = () => {
    selectChip('#audioChips', 'data-a', b.dataset.a); saveSettings();
  }));

  ['#selSubs', '#chkEmbedSubs', '#chkEmbedThumb', '#chkEmbedMeta', '#chkPlaylist']
    .forEach((s) => { $(s).onchange = saveSettings; });
  $('#items').oninput = syncPlFromItems;

  $('#selBrowser').onchange = () => { syncCookieUi(); saveSettings(); };

  // 合集目录：点条目勾选，勾中的序号自动填进「合集下载范围」
  $('#plList').onclick = (ev) => {
    const li = ev.target.closest('li.pl-item');
    if (!li) return;
    const i = Number(li.dataset.i);
    if (!state.plSelected) state.plSelected = new Set();
    if (state.plSelected.has(i)) { state.plSelected.delete(i); li.classList.remove('sel'); }
    else { state.plSelected.add(i); li.classList.add('sel'); }
    syncPlItems();
  };
  $('#btnCookiesFolder').onclick = () => {
    const f = state.cookiesFile || '';
    const dir = f.replace(/[\\/][^\\/]*$/, '');
    openPath(dir || '');
  };

  $('#outDir').onchange = saveSettings;

  $('#selProxy').onchange = () => { syncProxyUi(); saveSettings(); };
  $('#proxy').onchange = saveSettings;

  $('#btnPick').onclick = () => openFolderPicker($('#outDir').value.trim());
  $('#fmClose').onclick = closeFolderPicker;
  $('#folderModal').onclick = (e) => { if (e.target.id === 'folderModal') closeFolderPicker(); };
  $('#fmUp').onclick = () => { if (state.fmParent) browseFolder(state.fmParent); };
  $('#fmOk').onclick = () => {
    if (!state.fmCur) return;
    $('#outDir').value = state.fmCur;
    saveSettings();
    closeFolderPicker();
    toast('已切换保存目录');
  };

  $('#btnOpenThis').onclick = () => openPath($('#outDir').value);
  $('#btnOpenOut').onclick = () => openPath($('#outDir').value);

  $('#btnStart').onclick = startDownload;

  $('#btnQuit').onclick = async () => {
    if (!confirm('关闭本地下载服务？已完成的下载不受影响。')) return;
    try { await api('/api/shutdown'); } catch { }
    document.body.innerHTML =
      '<div style="padding:60px;text-align:center;color:#9aa6b8;font:15px system-ui">服务已关闭，可以关掉这个页面了。</div>';
  };

  $('#btnClearLog').onclick = () => { $('#log').textContent = '—'; };

  $('#btnClearQueue').onclick = async () => {
    const running = state.jobs.filter((j) => j.status === 'running').length;
    const done = state.jobs.length - running;
    if (!done) return toast(running ? '正在下载的任务不能清，等它结束再清' : '队列已经是空的', true);
    const ask = running
      ? `清掉 ${done} 条已结束的记录？正在下载的 ${running} 条会保留。`
      : `清空任务队列（${done} 条记录）？已下载的文件不会被删除。`;
    if (!confirm(ask)) return;
    try {
      const r = await api('/api/clear-jobs', {});
      toast(`已清掉 ${(r && r.removed) || done} 条记录`);
      state.selectedJob = null;
      $('#logTitle').textContent = '日志';
      $('#log').textContent = '选择一个任务查看详细日志';
      pollJobs();
    } catch (e) { toast('清空失败：' + e.message, true); }
  };
}

function openPath(p) {
  if (!p) return toast('目录为空', true);
  api('/api/open-folder', { path: p });
}

/* ---------------- 标签页 / 批量 ---------------- */
function switchTab(tab) {
  $$('#urlTabs button').forEach((b) => b.classList.toggle('active', b.dataset.tab === tab));
  $('#paneSingle').classList.toggle('hidden', tab !== 'single');
  $('#paneBatch').classList.toggle('hidden', tab !== 'batch');
  if (tab === 'batch') $('#batchUrls').focus();
  else $('#url').focus();
}

function collectUrls(text) {
  let list = text.match(/https?:\/\/[^\s"'<>]+/g) || [];
  if (!list.length) list = text.split(/\r?\n/).map((s) => s.trim()).filter(Boolean);
  list = list.map((u) => u.replace(/[，。,.;；、)】]+$/, ''));
  return [...new Set(list)];
}

async function startBatch() {
  const urls = collectUrls($('#batchUrls').value);
  if (!urls.length) { toast('先粘贴链接，每行一个', true); return; }

  const btn = $('#btnBatch');
  btn.disabled = true;
  const body = downloadBody('', '');

  let ok = 0;
  for (let i = 0; i < urls.length; i++) {
    $('#batchCount').textContent = '正在加入 ' + (i + 1) + '/' + urls.length;
    try {
      const r = await api('/api/download', { ...body, url: urls[i], title: urls[i] });
      if (r.ok) ok++;
    } catch { }
  }

  btn.disabled = false;
  $('#batchCount').textContent = '已加入 ' + ok + ' 个任务';
  $('#batchUrls').value = '';
  toast('已加入 ' + ok + ' 个任务');
  pollJobs();
}

function downloadBody(url, title) {
  return {
    url,
    title,
    mode: currentMode(),
    quality: activeChip('#qualityChips', 'data-q'),
    audioFormat: activeChip('#audioChips', 'data-a'),
    subs: $('#selSubs').value,
    embedSubs: $('#chkEmbedSubs').checked,
    embedThumb: $('#chkEmbedThumb').checked,
    embedMeta: $('#chkEmbedMeta').checked,
    playlist: $('#chkPlaylist').checked,
    items: $('#items').value.trim(),
    browser: $('#selBrowser').value,
    proxy: proxyValue(),
    outDir: $('#outDir').value.trim(),
  };
}

/* ---------------- 解析 ---------------- */
async function doParse() {
  if (state.parsing) return;
  const url = $('#url').value.trim();
  if (!url) { toast('先粘贴一个链接', true); return; }

  state.parsing = true;
  state.info = null;
  $('#items').value = '';
  state.plSelected = new Set();
  $('#btnParse').disabled = true;
  const hint = $('#parseHint');
  hint.className = 'hint busy';
  hint.textContent = '正在解析站点信息…';
  $('#infoCard').classList.add('hidden');

  try {
    const r = await api('/api/info', { url });
    if (!r.ok) throw new Error(r.error || '解析失败');

    const t = await waitTask(r.id, (x) => {
      if (x.status === 'running') hint.textContent = '正在解析站点信息…';
    });

    if (t.status === 'done' && t.data) {
      state.info = t.data;
      renderInfo(t.data);
      hint.textContent = '解析成功，选好参数后点击「开始下载」';
      hint.className = 'hint';
    } else {
      const msg = (t.error || '').replace(/^ERROR:\s*/i, '');
      hint.className = 'hint err';
      hint.textContent = '解析失败：' + (msg || '未知错误') + '（需要登录的内容请在下方选择 Cookie 来源）';
    }
  } catch (e) {
    hint.className = 'hint err';
    hint.textContent = '解析失败：' + e.message;
  } finally {
    state.parsing = false;
    $('#btnParse').disabled = false;
  }
}

function renderInfo(d) {
  const card = $('#infoCard');
  card.classList.remove('hidden');
  const isPl = d.kind === 'playlist';

  const img = $('#thumb');
  if (d.thumbnail) {
    img.onerror = () => { img.style.display = 'none'; };
    img.src = '/api/thumb?u=' + encodeURIComponent(d.thumbnail);
    img.style.display = 'block';
  } else { img.removeAttribute('src'); img.style.display = 'none'; }

  $('#dur').textContent = isPl ? '' : (d.durationText || '');
  $('#dur').style.display = (!isPl && d.durationText) ? '' : 'none';
  $('#liveTag').classList.toggle('hidden', !d.isLive);
  $('#plBadge').classList.toggle('hidden', !isPl);

  $('#vTitle').textContent = d.title || '(无标题)';

  const sub = [];
  if (d.uploader) sub.push('<span>' + esc(d.uploader) + '</span>');
  if (isPl) sub.push('<span>合集 · ' + (d.entryCount || 0) + ' 个视频</span>');
  if (d.uploadDate) sub.push('<span>' + d.uploadDate + '</span>');
  if (d.viewCount) sub.push('<span>' + fmtNum(d.viewCount) + ' 次观看</span>');
  $('#vSub').innerHTML = sub.join('');

  const chips = [];
  if (d.extractor) chips.push('<span class="badge">' + esc(d.extractor) + '</span>');
  if (d.id) chips.push('<span class="badge">' + esc(d.id) + '</span>');
  $('#vChips').innerHTML = chips.join('');

  // 合集目录
  $('#playlistBox').classList.toggle('hidden', !isPl);
  $('#fieldItems').classList.toggle('hidden', !isPl);
  if (isPl) {
    $('#chkPlaylist').checked = true;
    const list = $('#plList');
    list.classList.add('hidden');
    $('#btnPlToggle').textContent = '展开合集目录（' + (d.entryCount || 0) + ' 个）';
    state.plSelected = new Set();
    list.innerHTML = (d.entries || [])
      .map((e, i) => '<li class="pl-item" data-i="' + (i + 1) + '">'
        + '<span class="num">' + (i + 1) + '</span>'
        + esc(e.title)
        + (e.duration ? '<span class="t">' + fmtDur(e.duration) + '</span>' : '')
        + '</li>')
      .join('');
    const shown = (d.entries || []).length;
    $('#vAvail').textContent = (d.entryCount > shown)
      ? '共 ' + d.entryCount + ' 个（列表仅显示前 ' + shown + ' 个，其余请手填序号）'
      : '可整批下载，也可点条目勾选只下其中几集';
  } else {
    state.plSelected = new Set();
    $('#chkPlaylist').checked = false;
    $('#vAvail').textContent = (d.heights && d.heights.length)
      ? '可用清晰度：' + d.heights.slice(0, 8).join('P / ') + 'P' : '';
  }
}

function fmtDur(sec) {
  if (!sec) return '';
  const s = Math.round(sec);
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), ss = s % 60;
  const p2 = (n) => String(n).padStart(2, '0');
  return h ? h + ':' + p2(m) + ':' + p2(ss) : p2(m) + ':' + p2(ss);
}

/* ---------------- 下载 ---------------- */
async function startDownload() {
  if (state.parsing) { toast('正在解析，请稍候…', true); return; }
  const url = $('#url').value.trim() || (state.info && state.info.webpage);
  if (!url) { toast('先粘贴一个链接', true); return; }

  const body = downloadBody(url, (state.info && state.info.title) || url);

  // 大合集且未限定范围时，先确认一次，避免一口气下几百个
  const info = state.info;
  if (info && info.kind === 'playlist' && !body.items && (info.entryCount || 0) > 20) {
    if (!confirm('这是 ' + info.entryCount + ' 个视频的合集，将全部下载。\n\n只想下几集，请在「合集下载范围」里填 1-10 或 1,3,5。\n\n确定全部下载吗？')) return;
  }

  $('#btnStart').disabled = true;
  try {
    const r = await api('/api/download', body);
    if (!r.ok) throw new Error(r.error || '启动失败');
    state.selectedJob = r.id;
    toast('已加入队列');
    pollJobs();
  } catch (e) {
    toast(e.message, true);
  } finally {
    setTimeout(() => ($('#btnStart').disabled = false), 600);
  }
}

/* ---------------- 队列轮询 ---------------- */
let pollLock = false;
async function pollJobs() {
  if (pollLock) return;
  pollLock = true;
  try {
    const r = await api('/api/jobs');
    if (r.ok) {
      state.jobs = r.jobs || [];
      renderQueue();
      if (state.selectedJob) loadLog(state.selectedJob);
    }
  } catch { }
  pollLock = false;
}

const STATUS_TEXT = { running: '下载中', done: '已完成', error: '失败', cancelled: '已取消' };

function renderQueue() {
  const box = $('#queue');
  $('#qCount').textContent = state.jobs.length;
  if (!state.jobs.length) {
    box.innerHTML = '<div class="empty">暂无任务</div>';
    return;
  }

  box.innerHTML = state.jobs
    .slice()
    .reverse()
    .map((j) => {
      const st = j.status;
      const indet = st === 'running' && (!j.percent || j.percent <= 0);
      const meta = [];
      if (st === 'running') {
        meta.push('<span class="pct">' + (j.percent || 0).toFixed(1) + '%</span>');
        if (j.total > 1 && j.item > 0) meta.push('<span>第 ' + j.item + '/' + j.total + ' 个</span>');
        if (j.size) meta.push('<span>' + esc(j.size) + '</span>');
        if (j.speed) meta.push('<span>' + esc(j.speed) + '</span>');
        if (j.eta && j.eta !== 'Unknown') meta.push('<span>剩余 ' + esc(j.eta) + '</span>');
        if (j.stage) meta.push('<span>' + esc(j.stage) + '</span>');
      } else if (st === 'done') {
        meta.push('<span>' + j.created + '</span>');
        meta.push('<span>' + (j.total > 1 ? '共 ' + j.total + ' 个已保存' : '已保存') + '</span>');
      } else {
        meta.push('<span>' + j.created + '</span>');
      }

      const actions = [];
      if (st === 'running') actions.push('<button class="ghost" data-act="cancel" data-id="' + j.id + '">取消</button>');
      if (st === 'done') actions.push('<button class="ghost" data-act="open" data-id="' + j.id + '">打开</button>');
      if (st === 'error') actions.push('<button class="ghost" data-act="retry" data-id="' + j.id + '">重试</button>');
      if (st === 'error' && j.errorKind === 'cookie') {
        actions.push('<button class="ghost" data-act="retry-nocookie" data-id="' + j.id + '">不带 Cookie 重试</button>');
      }
      actions.push('<button class="ghost" data-act="log" data-id="' + j.id + '">日志</button>');

      const pct = st === 'done' ? 100 : (j.percent || 0);

      return `
      <div class="job ${j.id === state.selectedJob ? 'selected' : ''}" data-id="${j.id}">
        <div class="job-top">
          <span class="job-title" title="${esc(j.title || j.url)}">${esc(j.title || j.url)}</span>
          <span class="status ${st}">${STATUS_TEXT[st] || st}</span>
        </div>
        <div class="bar ${indet ? 'indet' : ''}"><i style="width:${pct}%"></i></div>
        <div class="job-meta">${meta.join('')}</div>
        ${j.error ? '<div class="job-err">' + esc(j.error) + '</div>' : ''}
        <div class="job-actions">${actions.join('')}</div>
      </div>`;
    })
    .join('');

  box.querySelectorAll('.job').forEach((el) => {
    el.onclick = (e) => {
      if (e.target.tagName === 'BUTTON') return;
      state.selectedJob = el.dataset.id;
      renderQueue();
      loadLog(el.dataset.id);
    };
  });

  box.querySelectorAll('button[data-act]').forEach((b) => {
    b.onclick = async (e) => {
      e.stopPropagation();
      const id = b.dataset.id;
      const act = b.dataset.act;
      if (act === 'cancel') {
        await api('/api/cancel/' + id, {});
        toast('已取消');
        pollJobs();
      } else if (act === 'open') {
        const job = state.jobs.find((x) => x.id === id);
        openPath((job && (job.file || job.outDir)) || '');
      } else if (act === 'log') {
        state.selectedJob = id;
        renderQueue();
        loadLog(id);
        $('#log').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      } else if (act === 'retry') {
        const job = state.jobs.find((x) => x.id === id);
        if (!job) return;
        $('#url').value = job.url;
        toast('参数已带回，确认后点「开始下载」');
      } else if (act === 'retry-nocookie') {
        const r = await api('/api/retry/' + id, { browser: 'none' });
        if (r.ok) { toast('已用「不使用 Cookie」重新排队'); pollJobs(); }
        else toast(r.error || '重试失败', true);
      }
    };
  });
}

/* ---------------- 日志 ---------------- */
let logJob = null;
async function loadLog(id) {
  if (logJob === id && document.hidden) return;
  logJob = id;
  try {
    const j = await api('/api/job/' + id);
    if (!j || j.ok === false) return;
    const el = $('#log');
    const atBottom = el.scrollHeight - el.scrollTop - el.clientHeight < 40;
    el.textContent = j.log || '（暂无日志输出）';
    $('#logTitle').textContent = '日志 · ' + (j.title || j.url || '');
    if (atBottom) el.scrollTop = el.scrollHeight;
  } catch { }
}

/* ---------------- 工具 ---------------- */
function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  }[c]));
}
function fmtNum(n) {
  if (n >= 1e8) return (n / 1e8).toFixed(1) + ' 亿';
  if (n >= 1e4) return (n / 1e4).toFixed(1) + ' 万';
  return String(n);
}

init();

/* ---------------- 目录选择器（网页内浏览，不依赖系统弹窗） ---------------- */
async function openFolderPicker(start) {
  state.fmCur = '';
  state.fmParent = null;
  $('#folderModal').classList.remove('hidden');
  $('#fmList').innerHTML = '<div class="fm-empty">读取中…</div>';
  $('#fmDrives').innerHTML = '';
  $('#fmHint').textContent = '';
  await browseFolder(start || '');
}

function closeFolderPicker() {
  $('#folderModal').classList.add('hidden');
}

async function browseFolder(p) {
  let d;
  try {
    d = await api('/api/ls?p=' + encodeURIComponent(p || ''));
  } catch (e) {
    $('#fmList').innerHTML = '<div class="fm-empty">读取失败，检查路径是否存在</div>';
    return;
  }
  if (!d || !d.ok) {
    $('#fmList').innerHTML = '<div class="fm-empty">读取失败</div>';
    return;
  }

  state.fmCur = d.path;
  state.fmParent = d.parent || null;
  $('#fmPath').textContent = d.path;
  $('#fmHint').textContent = '将保存到此处';
  $('#fmUp').disabled = !d.parent;

  $('#fmDrives').innerHTML = (d.drives || [])
    .map((v) => '<button data-path="' + esc(v.path) + '">💽 ' + esc(String(v.name).replace(/\\+$/, '')) + '</button>')
    .join('');

  const dirs = d.dirs || [];
  $('#fmList').innerHTML = dirs.length
    ? dirs.map((v) => '<div class="fm-row" data-path="' + esc(v.path) + '"><span class="ic">📁</span><span>' + esc(v.name) + '</span></div>').join('')
    : '<div class="fm-empty">这个目录下没有子文件夹（可直接点「用这个目录」）</div>';

  $$('#fmList .fm-row, #fmDrives button').forEach((el) => {
    el.onclick = () => browseFolder(el.getAttribute('data-path'));
  });
}
