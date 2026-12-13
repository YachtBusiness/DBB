/* Crosstabs embeds: resizes embedded polls to fit. Partner sites add this once, after their poll iframes:
   <iframe src="…/polls/<code>/embed" data-ct-poll …></iframe><script async src="…/crosstabs/embed.js"></script> */
(function () {
  if (window.__ctEmbed) return; window.__ctEmbed = true;
  window.addEventListener('message', function (ev) {
    var d = ev.data; if (!d || typeof d.ctPollHeight !== 'number') return;
    var fs = document.querySelectorAll('iframe[data-ct-poll]');
    for (var i = 0; i < fs.length; i++) if (fs[i].contentWindow === ev.source) fs[i].style.height = Math.min(Math.max(d.ctPollHeight, 120), 2000) + 'px';
  });
})();
