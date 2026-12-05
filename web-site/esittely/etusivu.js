// R774 (t369u): molaplan.com/ is the front page; the web app is at /app/. This runs first and sends
// everybody who expects the app there on to /app/ (before anything of the front page is shown):
//  * an installed app that still starts at "/" (iPhone home-screen app, older PWA installs) –
//    display-mode standalone / navigator.standalone;
//  * a browser that already has Molaplan data (signed in, guest use, saved config) – keys
//    "flutter.molaplan.*" (shared_preferences) and "molaplan.*" (secret store) in localStorage;
//  * old deep links: /?tile= /?view= /?run= /?price= /?ff= … (any query except marketing tags), a
//    route in the hash (#/…) or an auth redirect (#access_token=…, #error=…), and any other
//    path (/e/…, /asentaja/…: the server answers unknown paths with this page).
// Never forwarded: /esittely/ (the same page for people who use the app) and /?info=1.
// The query string and hash are passed on unchanged.
(function (root) {
  var MARKETING = /^(utm_[a-z]+|fbclid|gclid|msclkid|ref|info)$/i;
  var HASH_APP = /^#(\/|.*(access_token|refresh_token|error|type=))/i;

  function decide(loc, env) {
    var path = loc.pathname || '/';
    if (path.indexOf('/esittely') === 0) return null;
    var target = '/app/' + (loc.search || '') + (loc.hash || '');
    if (path !== '/' && path !== '/index.html') return target;
    var params = new URLSearchParams(loc.search || '');
    if (params.has('info')) return null;
    var keys = Array.from(params.keys());
    for (var i = 0; i < keys.length; i++) if (!MARKETING.test(keys[i])) return target;
    if (HASH_APP.test(loc.hash || '')) return target;
    if (env && (env.standalone || env.hasAppData)) return target;
    return null;
  }

  function environment() {
    var env = { standalone: false, hasAppData: false };
    try {
      env.standalone = navigator.standalone === true ||
        ['standalone', 'fullscreen', 'minimal-ui'].some(function (m) {
          return root.matchMedia && root.matchMedia('(display-mode: ' + m + ')').matches;
        });
    } catch (e) { /* ignore */ }
    try {
      for (var i = 0; i < localStorage.length; i++) {
        var k = localStorage.key(i) || '';
        if (k.indexOf('flutter.molaplan.') === 0 || k.indexOf('molaplan.') === 0) { env.hasAppData = true; break; }
      }
    } catch (e) { /* storage blocked: treated as a new visitor */ }
    return env;
  }

  if (typeof module !== 'undefined' && module.exports) { module.exports = { decide: decide }; return; }

  var loc = root.location;
  // R254: one address – www.molaplan.com goes to molaplan.com.
  if (loc.hostname === 'www.molaplan.com') {
    loc.replace('https://molaplan.com' + loc.pathname + loc.search + loc.hash);
    return;
  }
  var go = decide(loc, environment());
  if (go) {
    document.documentElement.className += ' forwarding';
    loc.replace(go);
  }
})(typeof window !== 'undefined' ? window : this);
