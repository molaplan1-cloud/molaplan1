// Shows the shop's public contact address (the same one the privacy notice shows), if the shop
// publishes one. Nothing is hard-coded here; without an answer the page just has the order form.
(function () {
  var URL_ = 'https://fhuqbzdumxlqmgibhobl.supabase.co';
  var KEY = 'sb_publishable_37EfuCKp5F9x5AieZH3qvA__oP-Z82a';
  fetch(URL_ + '/rest/v1/rpc/shop_public_info', {
    method: 'POST',
    headers: { apikey: KEY, authorization: 'Bearer ' + KEY, 'content-type': 'application/json' },
    body: '{}',
  }).then(function (r) { return r.json(); }).then(function (i) {
    var m = i && typeof i.contact_email === 'string' ? i.contact_email : '';
    if (!/^[^\s@<>"']+@[^\s@<>"']+\.[^\s@<>"']+$/.test(m)) return;
    var a = document.getElementById('yhteys-linkki');
    a.textContent = m;
    a.href = 'mailto:' + m;
    document.getElementById('yhteys').hidden = false;
  }).catch(function () {});
})();
