# Entscheidungen

## 2026-12-01: Konfigurierbare Ablaufwarnung

- `-ExceptionExpiryWarningDays` ist an beiden öffentlichen Einstiegspunkten eine nichtnegative 32-Bit-Ganzzahl mit Standardwert 30.
- Die Kalendertagesgrenze ist inklusiv. Die Differenz wird direkt verglichen, damit auch `[int]::MaxValue` keinen Datumsüberlauf auslöst.
- Nur aktuelle, auf fehlgeschlagene Prüfungen angewandte Ausnahmen warnen. Status, Zähler und Exit-Codes bleiben unverändert; abgelaufene Ausnahmen erhalten nur den vorhandenen Ablaufhinweis.
- HTML, Markdown und JSON verwenden dieselben `evidence.notes`. Markdown zeigt den separat formatierten Demo-Hinweis nicht doppelt.
- Das Beispiel verwendet den festen Zeitpunkt `2027-03-20T12:00:00Z` und 14 Tage, damit `GS-W11-052` mit Ablauf `2027-03-31` deterministisch warnt.
