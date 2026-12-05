// R254: www.molaplan.com -> molaplan.com (one address: one sign-in, one installed app).
if (location.hostname === 'www.molaplan.com') {
  location.replace('https://molaplan.com' + location.pathname + location.search + location.hash);
  throw new Error('redirecting to molaplan.com');
}
{{flutter_js}}
{{flutter_build_config}}

// R252: Molaplan's own service worker (offline app shell, installable PWA). Flutter's built-in
// one is deprecated, so it is not used.
// R774 (t369u): the app lives at /app/, but the worker stays at /sw.js with scope "/": it is the same
// registration the app had before the move, so an installed app updates in place (no second worker).
// It only answers for the app's own files (see sw.template.js), everything else is left to the network.
if ('serviceWorker' in navigator) {
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('/sw.js', { scope: '/' }).catch(function (e) { console.warn('sw', e); });
  });
}

// R760 (t361u): an installed app (iPhone home-screen app, Android/desktop PWA) stays alive for days
// and is only resumed, so a new release was never picked up. Look for a new service worker on start,
// on every resume and every 30 min; when the new version has taken over, reload – at once when the
// app is in the background, otherwise after a small "Update" prompt (and anyway the next time it is
// sent to the background). Data lives in storage, so nothing is lost by the reload.
(function () {
  if (!('serviceWorker' in navigator)) return;
  var fi = String(navigator.language || '').toLowerCase().indexOf('fi') === 0;
  var hadController = !!navigator.serviceWorker.controller;
  var pending = false;
  var reloading = false;
  function reloadNow() {
    if (reloading) return;
    reloading = true;
    location.reload();
  }
  function prompt() {
    if (document.getElementById('molaplan-update')) return;
    var b = document.createElement('div');
    b.id = 'molaplan-update';
    b.setAttribute('role', 'status');
    b.style.cssText = 'position:fixed;left:12px;right:12px;bottom:max(12px,env(safe-area-inset-bottom));z-index:2147483647;' +
      'display:flex;align-items:center;gap:12px;padding:12px 14px;border-radius:14px;background:#1f2a30;color:#e6eef0;' +
      'font:15px/1.3 system-ui,-apple-system,sans-serif;box-shadow:0 4px 18px rgba(0,0,0,.4)';
    var t = document.createElement('span');
    t.style.cssText = 'flex:1';
    t.textContent = fi ? 'Uusi Molaplan-versio on valmis.' : 'A new version of Molaplan is ready.';
    var u = document.createElement('button');
    u.textContent = fi ? 'Päivitä' : 'Update';
    u.style.cssText = 'border:0;border-radius:10px;padding:10px 16px;background:#2ec4b6;color:#06201d;font:600 15px system-ui,-apple-system,sans-serif';
    u.onclick = reloadNow;
    b.appendChild(t);
    b.appendChild(u);
    document.body.appendChild(b);
  }
  function check() {
    navigator.serviceWorker.getRegistration().then(function (r) {
      if (r) r.update().catch(function () {});
    }).catch(function () {});
  }
  navigator.serviceWorker.addEventListener('controllerchange', function () {
    if (!hadController) { hadController = true; return; } // the very first install is not an update
    if (document.visibilityState === 'hidden') { reloadNow(); return; }
    pending = true;
    prompt();
  });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') {
      if (pending) reloadNow();
    } else {
      check();
    }
  });
  window.addEventListener('load', function () {
    setTimeout(check, 3000);
    setInterval(check, 30 * 60 * 1000);
  });
})();

_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    const s = document.getElementById('splash');
    await appRunner.runApp();
    if (s) s.remove();
  },
});
