import Foundation

/// 内嵌的网页（与 Android 版保持同一份内容），供 WebServer 直接返回
enum WebPages {
    static let index: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>局域网工具箱</title>
<style>
* { box-sizing: border-box; }
body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Segoe UI", sans-serif; background: #f4f6fb; color: #1a1b1f; }
header { background: #1F5FD6; color: #fff; padding: 22px 20px; }
header h1 { margin: 0; font-size: 22px; font-weight: 600; }
header p { margin: 6px 0 0; opacity: 0.85; font-size: 13px; }
main { max-width: 720px; margin: 0 auto; padding: 20px; display: grid; gap: 16px; }
a.card { display: block; text-decoration: none; color: inherit; background: #fff; border-radius: 20px; padding: 22px; box-shadow: 0 1px 4px rgba(0,0,0,0.06); }
a.card h2 { margin: 0 0 6px; font-size: 19px; color: #1F5FD6; }
a.card p { margin: 0; font-size: 14px; color: #5a5d66; line-height: 1.6; }
.foot { text-align: center; font-size: 12px; color: #8a8d96; padding: 8px 0 24px; }
</style>
</head>
<body>
<header>
  <h1>局域网工具箱</h1>
  <p>同一 Wi-Fi 下的设备现在就可以使用下面这些功能</p>
</header>
<main>
  <a class="card" href="/docs">
    <h2>文档协作</h2>
    <p>多人同时在线编辑共享文档，输入即自动保存，其他人的修改 1～2 秒内同步显示，无需安装任何软件。</p>
  </a>
  <a class="card" href="/files">
    <h2>文件共享站</h2>
    <p>用浏览器上传、下载、管理本机共享目录里的文件，手机和电脑之间互传文件不用数据线。</p>
  </a>
</main>
<div class="foot">__DEVICE__ · 端口 __PORT__</div>
</body>
</html>
"""#

    static let docs: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>局域网工具箱 · 文档协作</title>
<style>
* { box-sizing: border-box; }
html, body { height: 100%; }
body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Segoe UI", sans-serif; background: #f4f6fb; color: #1a1b1f; display: flex; flex-direction: column; }
header { background: #1F5FD6; color: #fff; padding: 12px 18px; display: flex; align-items: center; gap: 14px; }
header h1 { margin: 0; font-size: 17px; font-weight: 600; flex: 1; }
header a { color: #fff; text-decoration: none; font-size: 13px; opacity: 0.9; border: 1px solid rgba(255,255,255,0.5); padding: 5px 10px; border-radius: 999px; }
.layout { flex: 1; display: flex; min-height: 0; }
aside { width: 220px; background: #fff; border-right: 1px solid #e6e8f0; display: flex; flex-direction: column; min-height: 0; }
aside button { margin: 12px; padding: 10px; border: none; border-radius: 12px; background: #1F5FD6; color: #fff; font-size: 14px; cursor: pointer; }
aside button:hover { background: #194fb3; }
#list { flex: 1; overflow-y: auto; padding: 0 8px 12px; }
.item { padding: 10px 10px; border-radius: 12px; cursor: pointer; margin-bottom: 4px; }
.item:hover { background: #f0f3fa; }
.item.active { background: #e3ebff; }
.item .t { font-size: 14px; font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.item .m { font-size: 11px; color: #8a8d96; margin-top: 2px; }
.empty { padding: 16px 10px; font-size: 13px; color: #8a8d96; }
main { flex: 1; display: flex; flex-direction: column; padding: 14px; min-width: 0; }
.toolbar { display: flex; align-items: center; gap: 10px; margin-bottom: 10px; }
#title { flex: 1; font-size: 18px; font-weight: 600; padding: 10px 12px; border: 1px solid #dfe2ee; border-radius: 12px; background: #fff; color: inherit; outline: none; }
#title:focus { border-color: #1F5FD6; }
#status { font-size: 12px; color: #5a5d66; white-space: nowrap; }
#content { flex: 1; width: 100%; resize: none; border: 1px solid #dfe2ee; border-radius: 16px; padding: 16px; font-size: 15px; line-height: 1.7; background: #fff; color: inherit; outline: none; font-family: inherit; }
#content:focus { border-color: #1F5FD6; }
@media (max-width: 640px) {
  .layout { flex-direction: column; }
  aside { width: 100%; max-height: 150px; border-right: none; border-bottom: 1px solid #e6e8f0; }
  aside button { margin: 8px; padding: 8px; }
  #list { display: flex; overflow-x: auto; overflow-y: hidden; padding: 0 8px 8px; }
  .item { min-width: 130px; margin-bottom: 0; }
  main { padding: 10px; }
  #status { font-size: 11px; }
}
</style>
</head>
<body>
<header>
  <h1>文档协作</h1>
  <a href="/files">文件共享站</a>
  <a href="/">首页</a>
</header>
<div class="layout">
  <aside>
    <button id="newBtn">＋ 新建文档</button>
    <div id="list"></div>
  </aside>
  <main>
    <div class="toolbar">
      <input id="title" placeholder="文档标题">
      <span id="status">就绪</span>
    </div>
    <textarea id="content" placeholder="在这里输入内容，其他设备会实时同步；也可以同时编辑同一篇文档…"></textarea>
  </main>
</div>
<script>
var cur = null;
var dirty = false;
var saveTimer = null;
var docsCache = [];

function el(id) { return document.getElementById(id); }
function enc(s) { return encodeURIComponent(s); }
function pad(n) { return n < 10 ? '0' + n : '' + n; }
function fmtTime(ms) { var d = new Date(ms); return pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds()); }
function setStatus(t) { el('status').textContent = t; }

function api(path, opts) {
  return fetch(path, opts).then(function (r) {
    if (!r.ok) { throw new Error('http ' + r.status); }
    return r.json();
  });
}

function renderList() {
  var box = el('list');
  box.innerHTML = '';
  if (docsCache.length === 0) {
    var empty = document.createElement('div');
    empty.className = 'empty';
    empty.textContent = '还没有文档，点上方按钮新建一篇';
    box.appendChild(empty);
    return;
  }
  docsCache.forEach(function (d) {
    var item = document.createElement('div');
    item.className = 'item' + (cur && cur.id === d.id ? ' active' : '');
    var t = document.createElement('div');
    t.className = 't';
    t.textContent = d.title || '未命名文档';
    var m = document.createElement('div');
    m.className = 'm';
    m.textContent = fmtTime(d.updatedAt) + ' · ' + d.size + ' 字';
    item.appendChild(t);
    item.appendChild(m);
    item.onclick = function () { openDoc(d.id); };
    box.appendChild(item);
  });
}

function loadList() {
  return api('/api/docs').then(function (r) {
    docsCache = r.docs || [];
    renderList();
  }).catch(function () {});
}

function openDoc(id) {
  if (dirty && cur) { saveNow(); }
  api('/api/docs/' + enc(id)).then(function (d) {
    cur = { id: d.id, rev: d.rev, updatedAt: d.updatedAt };
    el('title').value = d.title;
    el('content').value = d.content;
    dirty = false;
    setStatus('已同步 ' + fmtTime(d.updatedAt));
    renderList();
  }).catch(function () { setStatus('打开失败'); });
}

function createDoc() {
  if (dirty && cur) { saveNow(); }
  api('/api/docs', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ title: '未命名文档' })
  }).then(function (r) {
    return loadList().then(function () { openDoc(r.id); });
  }).catch(function () { setStatus('新建失败'); });
}

function saveNow() {
  if (!cur) { return; }
  if (saveTimer) { clearTimeout(saveTimer); saveTimer = null; }
  var id = cur.id;
  var title = el('title').value || '未命名文档';
  var content = el('content').value;
  dirty = false;
  setStatus('保存中…');
  api('/api/docs/' + enc(id), {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ title: title, content: content })
  }).then(function (r) {
    if (cur && cur.id === id) {
      cur.rev = r.rev;
      cur.updatedAt = r.updatedAt;
      setStatus('已保存 ' + fmtTime(r.updatedAt));
    }
  }).catch(function () {
    dirty = true;
    setStatus('保存失败，稍后重试');
  });
}

function scheduleSave() {
  dirty = true;
  setStatus('编辑中…');
  if (saveTimer) { clearTimeout(saveTimer); }
  saveTimer = setTimeout(saveNow, 900);
}

function poll() {
  loadList();
  if (cur && !dirty && !saveTimer) {
    var id = cur.id;
    api('/api/docs/' + enc(id)).then(function (d) {
      if (!cur || cur.id !== id || dirty) { return; }
      if (d.updatedAt !== cur.updatedAt) {
        cur.rev = d.rev;
        cur.updatedAt = d.updatedAt;
        el('title').value = d.title;
        el('content').value = d.content;
        setStatus('已同步其他人的修改 ' + fmtTime(d.updatedAt));
      }
    }).catch(function () {});
  }
}

el('content').addEventListener('input', scheduleSave);
el('title').addEventListener('input', scheduleSave);
el('newBtn').addEventListener('click', createDoc);
window.addEventListener('beforeunload', function () {
  if (dirty && cur && navigator.sendBeacon) {
    var blob = new Blob([JSON.stringify({ title: el('title').value, content: el('content').value })], { type: 'application/json' });
    navigator.sendBeacon('/api/docs/' + enc(cur.id), blob);
  }
});

setInterval(poll, 1500);
loadList().then(function () {
  if (docsCache.length > 0) { openDoc(docsCache[0].id); }
});
</script>
</body>
</html>
"""#

    static let files: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>局域网工具箱 · 文件共享站</title>
<style>
* { box-sizing: border-box; }
body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", "Segoe UI", sans-serif; background: #f4f6fb; color: #1a1b1f; }
header { background: #1F5FD6; color: #fff; padding: 12px 18px; display: flex; align-items: center; gap: 14px; }
header h1 { margin: 0; font-size: 17px; font-weight: 600; flex: 1; }
header a { color: #fff; text-decoration: none; font-size: 13px; opacity: 0.9; border: 1px solid rgba(255,255,255,0.5); padding: 5px 10px; border-radius: 999px; }
main { max-width: 760px; margin: 0 auto; padding: 16px; }
.drop { border: 2px dashed #b9c4e0; border-radius: 20px; background: #fff; padding: 26px 16px; text-align: center; transition: all 0.15s; }
.drop.over { border-color: #1F5FD6; background: #eaf0ff; }
.drop p { margin: 0 0 12px; font-size: 14px; color: #5a5d66; }
button, .btn { display: inline-block; text-decoration: none; border: none; border-radius: 12px; padding: 9px 16px; font-size: 14px; background: #1F5FD6; color: #fff; cursor: pointer; }
button:hover, .btn:hover { background: #194fb3; }
.btn.danger { background: #fff; color: #c62828; border: 1px solid #f0c4c4; }
.btn.danger:hover { background: #fdecec; }
#progress { margin-top: 12px; }
.pline { background: #fff; border-radius: 10px; padding: 8px 12px; margin-bottom: 6px; font-size: 13px; color: #333; }
h2 { font-size: 15px; margin: 22px 4px 10px; color: #444; }
.row { background: #fff; border-radius: 16px; padding: 12px 14px; display: flex; align-items: center; gap: 10px; margin-bottom: 8px; }
.row .info { flex: 1; min-width: 0; }
.row .name { font-size: 14px; font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.row .meta { font-size: 12px; color: #8a8d96; margin-top: 2px; }
.empty { color: #8a8d96; font-size: 13px; padding: 18px; text-align: center; background: #fff; border-radius: 16px; }
</style>
</head>
<body>
<header>
  <h1>文件共享站</h1>
  <a href="/docs">文档协作</a>
  <a href="/">首页</a>
</header>
<main>
  <div class="drop" id="drop">
    <p>把文件拖到这里直接上传，手机、电脑都可以</p>
    <button id="pickBtn">选择文件上传</button>
    <input type="file" id="picker" multiple style="display:none">
  </div>
  <div id="progress"></div>
  <h2>共享目录</h2>
  <div id="list"></div>
</main>
<script>
function el(id) { return document.getElementById(id); }
function fmtSize(b) {
  if (b < 1024) { return b + ' B'; }
  if (b < 1048576) { return (b / 1024).toFixed(1) + ' KB'; }
  if (b < 1073741824) { return (b / 1048576).toFixed(1) + ' MB'; }
  return (b / 1073741824).toFixed(2) + ' GB';
}
function pad(n) { return n < 10 ? '0' + n : '' + n; }
function fmtTime(ms) {
  var d = new Date(ms);
  return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
}

function loadList() {
  fetch('/api/files').then(function (r) { return r.json(); }).then(function (r) {
    var box = el('list');
    box.innerHTML = '';
    var files = r.files || [];
    if (files.length === 0) {
      var e = document.createElement('div');
      e.className = 'empty';
      e.textContent = '共享目录是空的，上传一个文件试试';
      box.appendChild(e);
      return;
    }
    files.forEach(function (f) {
      var row = document.createElement('div');
      row.className = 'row';
      var info = document.createElement('div');
      info.className = 'info';
      var n = document.createElement('div');
      n.className = 'name';
      n.textContent = f.name;
      var m = document.createElement('div');
      m.className = 'meta';
      m.textContent = fmtSize(f.size) + ' · ' + fmtTime(f.mtime);
      info.appendChild(n);
      info.appendChild(m);
      var a = document.createElement('a');
      a.className = 'btn';
      a.textContent = '下载';
      a.href = '/f/' + encodeURIComponent(f.name);
      a.setAttribute('download', f.name);
      var del = document.createElement('button');
      del.className = 'btn danger';
      del.textContent = '删除';
      del.onclick = function () {
        if (!confirm('确定删除 ' + f.name + ' 吗？')) { return; }
        fetch('/api/files/' + encodeURIComponent(f.name), { method: 'DELETE' }).then(function () { loadList(); });
      };
      row.appendChild(info);
      row.appendChild(a);
      row.appendChild(del);
      box.appendChild(row);
    });
  }).catch(function () {});
}

function uploadOne(file, label) {
  return new Promise(function (resolve) {
    var xhr = new XMLHttpRequest();
    xhr.open('PUT', '/upload/' + encodeURIComponent(file.name));
    xhr.upload.onprogress = function (e) {
      if (e.lengthComputable) {
        label.textContent = file.name + '  ' + Math.floor(e.loaded * 100 / e.total) + '%';
      }
    };
    xhr.onload = function () {
      label.textContent = file.name + (xhr.status >= 200 && xhr.status < 300 ? '  上传完成' : '  上传失败');
      resolve();
    };
    xhr.onerror = function () {
      label.textContent = file.name + '  上传失败';
      resolve();
    };
    xhr.send(file);
  });
}

function uploadFiles(fileList) {
  var box = el('progress');
  box.innerHTML = '';
  var chain = Promise.resolve();
  var arr = Array.prototype.slice.call(fileList);
  arr.forEach(function (file) {
    var label = document.createElement('div');
    label.className = 'pline';
    label.textContent = file.name;
    box.appendChild(label);
    chain = chain.then(function () { return uploadOne(file, label); });
  });
  chain.then(function () { setTimeout(loadList, 300); });
}

el('pickBtn').onclick = function () { el('picker').click(); };
el('picker').onchange = function (e) {
  if (e.target.files && e.target.files.length > 0) {
    uploadFiles(e.target.files);
    el('picker').value = '';
  }
};
var drop = el('drop');
drop.ondragover = function (e) { e.preventDefault(); drop.classList.add('over'); };
drop.ondragleave = function () { drop.classList.remove('over'); };
drop.ondrop = function (e) {
  e.preventDefault();
  drop.classList.remove('over');
  if (e.dataTransfer && e.dataTransfer.files.length > 0) { uploadFiles(e.dataTransfer.files); }
};
loadList();
setInterval(loadList, 4000);
</script>
</body>
</html>
"""#
}
