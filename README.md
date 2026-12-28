# Dart-Turnier

Turnier-Scorer für Dart: Gruppenphase, K.-o.-Baum, Spiel um Platz 3, Legs und Sets, Live-Scoring auf mehreren Boards, Statistiken, virtueller Caller, Zuschauer-Ansicht per QR-Code sowie Export als Excel und PDF.

Die App ist eine einzige Datei (`index.html`) und läuft über GitHub Pages. Die Daten liegen in einer Supabase-Datenbank.

## Rollen

- **Turnierleitung:** meldet sich mit dem Passwort an und verwaltet alles (Turniere, Geräte, Export, Löschen).
- **Scoring-Gerät:** tippt auf „Als Scoring-Gerät beitreten“, wählt das Turnier und wartet, bis die Turnierleitung es unter „Geräte“ freigibt. Danach heißt es Board 1, Board 2 …
- **Zuschauer:** öffnen den QR-Code bzw. Link des Turniers und sehen alles live, ohne Konto. Sie können nichts eintragen.

## Einrichtung der Datenbank (einmalig)

1. Im Supabase-Dashboard links auf **SQL Editor**.
2. Den kompletten Inhalt von [`supabase-setup.sql`](supabase-setup.sql) einfügen und auf **Run** tippen.
3. Die App öffnen und als Erstes das Passwort der Turnierleitung festlegen.

Das Skript darf mehrmals ausgeführt werden; vorhandene Daten bleiben erhalten.

## Passwort der Turnierleitung vergessen

Im Supabase-Dashboard im **SQL Editor** ausführen:

```sql
delete from public.secrets where k = 'admin_pw';
delete from public.sessions where kind = 'admin';
```

Danach in der App ein neues Passwort festlegen. Turniere und Ergebnisse bleiben erhalten.

## Wichtig zum kostenlosen Supabase-Tarif

- Nach 7 Tagen ohne Nutzung wird das Projekt pausiert. Im Supabase-Dashboard mit einem Klick wieder starten, am besten am Tag vor dem Turnier.
- Boards und Turnierleitung bekommen Änderungen sofort (Live-Verbindung). Zuschauer fragen alle 5 Sekunden nach Änderungen; so bleibt auch ein Turnier mit 100 Zuschauern in den Grenzen des kostenlosen Tarifs.

## Testen ohne Datenbank

`index.html?offline` öffnet die App im Test-Modus: Alles bleibt in diesem Browser.
