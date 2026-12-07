// The device's own page (Finnish): setup network (Wi-Fi) and the local thermostat view with faults.
#pragma once
static const char kPage[] PROGMEM = R"HTML(<!doctype html><html lang="fi"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Molaplan</title>
<style>
body{font-family:system-ui,sans-serif;margin:0;background:#f3f5f7;color:#1c2430}
main{max-width:420px;margin:0 auto;padding:16px}
.card{background:#fff;border-radius:14px;padding:16px;margin:12px 0;box-shadow:0 1px 3px #0002}
h1{font-size:20px;margin:8px 0}h2{font-size:16px;margin:0 0 8px}
.dial{text-align:center}.big{font-size:56px;font-weight:600}.muted{color:#667}
button{font-size:16px;padding:10px 14px;border-radius:10px;border:1px solid #ccd;background:#fff;margin:3px}
button.on{background:#1565c0;color:#fff;border-color:#1565c0}
input,select{font-size:16px;padding:9px;border-radius:8px;border:1px solid #ccd;width:100%;box-sizing:border-box;margin:4px 0}
.fault{background:#fdecea;color:#8a1c12;border-radius:8px;padding:8px;margin:4px 0}
.ok{background:#e8f5e9;color:#1b5e20;border-radius:8px;padding:8px}
.row{display:flex;justify-content:space-between;align-items:center}
.hide{display:none}
</style></head><body><main>
<h1 id="title">Molaplan</h1>
<div id="login" class="card"><h2>Kirjaudu laitteelle</h2>
<p class="muted">Syötä laitteen tarrassa oleva 8-numeroinen asetuskoodi.</p>
<input id="pin" type="password" inputmode="numeric" autocomplete="off" maxlength="8" placeholder="Asetuskoodi">
<button class="on" onclick="login()">Kirjaudu</button><p id="lerr" class="fault hide"></p></div>
<div id="setup" class="card hide"><h2>Yhdistä Wi-Fi-verkkoon</h2>
<p class="muted">Valitse kodin verkko ja anna sen salasana. Laite yhdistää Molaplan-palveluun itse.</p>
<select id="ssids"></select><input id="ssid" placeholder="Tai kirjoita verkon nimi">
<input id="pass" type="password" placeholder="Wi-Fi-salasana">
<button class="on" onclick="wifi()">Tallenna ja yhdistä</button> <button onclick="scan()">Hae verkot</button>
<p id="wmsg" class="muted"></p></div>
<div id="thermo" class="hide">
<div class="card dial"><div class="muted">Huonelämpö</div><div class="big" id="room">–</div>
<div class="row"><button onclick="step(-0.5)">−</button><div><div class="muted">Tavoite</div><b id="sp" style="font-size:28px">–</b></div><button onclick="step(0.5)">+</button></div>
<p><button id="pw" onclick="power()">Päällä</button></p></div>
<div class="card"><h2>Tila</h2><div id="modes"></div>
<h2 style="margin-top:12px">Puhallin</h2><select id="fan" onchange="send({fan:this.value})">
<option value="auto">Automaattinen</option><option value="min">Hiljaisin</option><option value="low">Pieni</option>
<option value="medium">Keskitaso</option><option value="high">Suuri</option><option value="max">Suurin</option></select></div>
<div class="card"><h2>Tilanne</h2><div id="faults"></div><p class="muted" id="net"></p><p class="muted" id="upd"></p></div>
<div class="card"><button onclick="$('setup').classList.remove('hide');scan()">Vaihda Wi-Fi-verkko</button></div>
</div><p id="msg" class="muted"></p></main><script>
let tok=sessionStorage.getItem('t')||'',st={},info={};
const $=i=>document.getElementById(i);
const M={heat:'Lämmitys',cool:'Jäähdytys',dry:'Kuivaus',fan:'Tuuletus',auto:'Automaatti'};
function show(id){for(const x of['login','setup','thermo'])$(x).classList.toggle('hide',x!==id)}
async function api(p,b){const r=await fetch(p,{method:b?'POST':'GET',headers:{'content-type':'application/json','x-token':tok},body:b?JSON.stringify(b):undefined});
if(r.status===401){tok='';sessionStorage.removeItem('t');show('login');throw 0}return r.json()}
async function login(){const pin=$('pin').value.trim();$('pin').value='';
const r=await fetch('/api/login',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({pin})});const j=await r.json();
if(!j.ok){$('lerr').textContent=j.error==='locked'?'Liian monta väärää yritystä. Odota '+Math.ceil(j.wait/1000)+' s.':'Väärä koodi.';$('lerr').classList.remove('hide');return}
tok=j.token;sessionStorage.setItem('t',tok);$('lerr').classList.add('hide');start()}
async function scan(){$('wmsg').textContent='Haetaan verkkoja…';try{const j=await api('/api/scan');
$('ssids').innerHTML=j.networks.map(n=>`<option>${n.ssid.replace(/</g,'&lt;')}</option>`).join('');$('wmsg').textContent=j.networks.length?'':'Verkkoja ei löytynyt – kirjoita nimi.'}catch(e){}}
async function wifi(){const ssid=$('ssid').value.trim()||$('ssids').value;if(!ssid)return;
const j=await api('/api/wifi',{ssid,pass:$('pass').value});$('pass').value='';
$('wmsg').textContent=j.ok?'Tallennettu. Laite yhdistää verkkoon – asetusverkko sulkeutuu hetken kuluttua. Ohjaa laitetta sen jälkeen Molaplan-sovelluksesta.':'Ei onnistunut: '+(j.error||'')}
function esc(t){return String(t).replace(/</g,'&lt;')}
function render(){const s=st;$('room').textContent=s.room==null?'–':s.room.toFixed(1)+' °C';$('sp').textContent=(+s.setpoint).toFixed(1)+' °C';
$('pw').textContent=s.power?'Päällä – sammuta':'Pois – käynnistä';$('pw').className=s.power?'on':'';
$('modes').innerHTML=Object.keys(M).map(m=>`<button class="${s.power&&s.mode===m?'on':''}" onclick="send({mode:'${m}'})">${M[m]}</button>`).join('');
$('fan').value=s.fan;const f=s.faults_text||[];
$('faults').innerHTML=f.length?f.map(t=>`<div class="fault">${esc(t)}</div>`).join(''):'<div class="ok">Ei vikoja</div>';
$('net').textContent=(s.wifi?'Wi-Fi: '+s.wifi+(s.rssi?' ('+s.rssi+' dBm)':''):'Ei Wi-Fi-yhteyttä')+' · '+(s.cloud?'Molaplan-palvelu yhdistetty':'ei yhteyttä palveluun');
$('upd').textContent='Päivitetty '+new Date().toLocaleTimeString('fi-FI')+' · ohjelmisto '+s.fw}
async function refresh(){try{st=await api('/api/state');render()}catch(e){}}
async function send(b){$('msg').textContent='';try{const j=await api('/api/cmd',Object.assign({cmd:'set'},b));
if(!j.ok)$('msg').textContent=j.error==='cooldown'?'Odota hetki ennen seuraavaa muutosta.':'Ei onnistunut: '+j.error;}catch(e){}setTimeout(refresh,600)}
function step(d){send({temp:Math.round(((+st.setpoint||21)+d)*2)/2})}
function power(){send({power:!st.power})}
async function start(){info=await (await fetch('/api/info')).json();$('title').textContent='Molaplan '+info.ap;
if(!tok)return show('login');if(info.setup&&!info.wifi_up){show('setup');scan()}else{show('thermo');refresh()}}
setInterval(()=>{if(tok&&!$('thermo').classList.contains('hide'))refresh()},10000);start();
</script></body></html>)HTML";
