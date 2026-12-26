/* 방문 통계 (Google Analytics 4). 측정 ID는 아래 한 곳에만 넣는다. 비어 있으면 아무것도 불러오지 않는다. */
(() => {
  "use strict";
  const GA_ID = "G-Q6GFD4ZJXZ";
  if (!GA_ID) return;

  window.dataLayer = window.dataLayer || [];
  window.gtag = function () { window.dataLayer.push(arguments); };
  gtag("js", new Date());
  gtag("set", "allow_google_signals", false);
  gtag("set", "allow_ad_personalization_signals", false);
  gtag("config", GA_ID);

  const s = document.createElement("script");
  s.async = true;
  s.src = "https://www.googletagmanager.com/gtag/js?id=" + GA_ID;
  document.head.appendChild(s);

  // GitHub·바깥 링크 클릭만 남긴다
  document.addEventListener("click", (e) => {
    const a = e.target.closest && e.target.closest('a[href^="http"]');
    if (!a || a.host === location.host) return;
    gtag("event", a.host === "github.com" ? "github_click" : "outbound_click", { link_url: a.href });
  });

  // 통계를 켤 때만 안내를 보인다 (defer 스크립트라 문서는 이미 읽힌 상태)
  const note = document.getElementById("ga-note");
  if (note) note.hidden = false;
})();
