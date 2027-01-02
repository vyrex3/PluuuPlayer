'use strict';
(() => {
  const KEY = 'pluuu-anmeldung', zeile = document.getElementById('text'), knopf = document.getElementById('knopf');
  let gemerkt = null;
  try { gemerkt = JSON.parse(localStorage.getItem(KEY)); } catch { /* Privates Fenster oder nichts da. */ }
  const ziel = weg(location.href, gemerkt, Date.now());
  const zeige = (text, beschriftung) => {
    zeile.textContent = text;
    if (beschriftung) { knopf.textContent = beschriftung; knopf.href = ziel.zu; knopf.hidden = false; }
  };
  if (ziel.was === 'hin') {
    try { localStorage.setItem(KEY, JSON.stringify(ziel.merken)); }
    catch { return zeige('Dein Browser lässt diese Seite nichts merken. Öffne den QR-Code in einem normalen Fenster, nicht im privaten.'); }
    zeige('Gleich geht es weiter zur Anmeldung …', 'Zur Anmeldung');
    return location.replace(ziel.zu);
  }
  try { localStorage.removeItem(KEY); } catch { /* Dann war auch nichts da. */ }
  // Die Anmeldung soll nicht im Verlauf stehen bleiben.
  if (ziel.was !== 'nichts') history.replaceState(null, '', location.pathname);
  if (ziel.was === 'fernseher') { zeige('Die Anmeldung geht jetzt an deinen Fernseher. Handy und Fernseher müssen im selben WLAN sein.', 'An den Fernseher schicken'); location.href = ziel.zu; }
  else if (ziel.was === 'app') { zeige('Fast fertig. Öffne jetzt Pluuu Player, falls das nicht von selbst passiert.', 'Pluuu Player öffnen'); location.href = ziel.zu; }
  else if (ziel.was === 'fehler') zeige(ziel.text);
  else zeige('Diese Seite gehört zu Pluuu Player. Starte die Anmeldung in der App oder am Fernseher.');
})();
