# Facturatie

Webapp om verkoopfacturen bij te houden; vervanger van Rompslomp (alleen het factuurdeel). Elke
gebruiker logt in met Google en heeft een eigen administratie (eigen onderneming, contacten en
facturen); gebruikers kunnen elkaars administratie openen. Taal in code-commentaar, docs, commits en UI: **Nederlands**.

Live: https://facturatie.vdzonsoftware.nl

## Wat kan het

- **Administraties**: elke gebruiker heeft een eigen administratie, maar iedere toegelaten gebruiker
  kan via de keuzelijst in het menu ook in die van de ander werken (header `X-Administration`).

- **Facturen**: lijst met filters (concept, nog niet betaald, verlopen, betaald, credit), zoeken,
  jaarkeuze; maken, bewerken, kopiëren, crediteren, verwijderen; PDF in de Rompslomp-indeling.
  Nummering zoals Rompslomp: jaar + maand + doorlopend volgnummer binnen het jaar (`2026040004`).
- **Betaalcontrole**: open facturen worden vergeleken met de bijschrijvingen op de rekening die je
  bij Instellingen kiest. Staat het factuurnummer in de bijschrijving en klopt het bedrag, dan
  wordt de factuur als betaald vastgelegd met de datum van de bijschrijving. Zelfde bedrag en
  klantnaam zonder nummer is een voorstel dat je zelf bevestigt. Handmatig (ook in bulk) als
  betaald markeren kan altijd.
- **Opmaak**: de PDF volgt de facturen uit Rompslomp (lettertype Kanit, zelfde maten en lijnen).
  De factuur is een A4. Per onderneming stel je briefpapier in (een paginavullende
  achtergrond; bij de import wordt die uit de nieuwste Rompslomp-factuur overgenomen) en een eigen
  betaaltekst met plaatshouders.
- **Bank**: de ingestelde rekening met alle bekende bijschrijvingen en per bijschrijving de factuur
  die ermee betaald is; vanaf een betaalde factuur spring je naar de bijbehorende bijschrijving.
- **Melding** bij het openen van de app als een factuur twee maanden of langer openstaat.
- **Jaaroverzicht**: omzet en btw per jaar, kwartaal, maand en klant, wat betaald is en wat
  openstaat; te downloaden als CSV.
- **Zip**: een selectie facturen (of een heel jaar) in één keer als zip met PDF's.
- **Contacten**: klanten beheren en bij een factuur kiezen.
- **Import uit Rompslomp**: zie hieronder.

## Opbouw

```
facturatie-backend/   Kotlin, Spring Boot 3.5, Java 21, Maven; JdbcTemplate + Flyway
facturatie_app/       Flutter web (nginx-container die /api/ doorzet naar de backend)
deploy/               kustomize-manifesten + SealedSecrets (ArgoCD synct deploy/base)
tools/                exportscript voor Rompslomp
```

- **Login**: zelfde opzet als robberts-assistent. De frontend levert een Google ID-token aan
  (`POST /api/v1/auth/google`), de backend controleert het en geeft een eigen HMAC-sessietoken
  terug. Alleen adressen in `FACT_ALLOWED_EMAILS` mogen erin; het e-mailadres is de eigenaar van
  de administratie.
- **Database**: centrale PostgreSQL op het cluster (database en rol `fact_prod`, zie
  `robberts-infrastructure/postgresql`). Lokaal en in tests H2 in PostgreSQL-modus.
- **Bank**: geen eigen bankkoppeling. De backend vraagt de bijschrijvingen cluster-intern op bij
  robberts-assistent (`GET /api/v1/internal/banking/accounts|credits`), beveiligd met een gedeeld
  geheim in `X-Service-Token` (`FACT_SERVICE_TOKEN` hier, `RA_FACTURATIE_TOKEN` daar).
- **Koppeling terug**: robberts-assistent toont de facturen van alle gebruikers via
  `GET /api/v1/internal/invoices` (zelfde geheim). `/api/v1/internal/` is van buitenaf dicht
  (nginx geeft 404).

## Lokaal draaien

```bash
cd facturatie-backend && FACT_PREVIEW_SKIP_GOOGLE_AUTH=true PORT=8791 mvn spring-boot:run
```

```bash
cd facturatie_app && flutter run -d chrome --dart-define=SKIP_GOOGLE_AUTH=true --dart-define=API_BASE_URL=http://localhost:8791
```

Met `FACT_PREVIEW_SKIP_GOOGLE_AUTH=true` slaat de backend de login over (gebruiker
`preview@facturatie.local`) en staat CORS open voor localhost. De gegevens staan dan in
`facturatie-backend/data/` (H2). Tests: `mvn test` en `flutter analyze`.

## Importeren uit Rompslomp

De gratis versie van Rompslomp heeft geen export, dus het script `tools/rompslomp-export.js`
leest alles uit met je eigen ingelogde sessie:

1. Log in op https://app.rompslomp.nl en open de pagina **Facturen**.
2. Open de console van de browser (F12 → Console), plak de inhoud van
   `tools/rompslomp-export.js` en druk op Enter.
3. Na een paar minuten downloadt de browser `rompslomp-export-<onderneming>.json` met alle
   facturen (alle jaren, inclusief de originele PDF's), contacten en je bedrijfsgegevens.
4. Log in op de facturatie-app en kies **Instellingen → Exportbestand inlezen**.

Met veel facturen wordt het bestand groot (de PDF's zitten erin; reken op ongeveer een halve MB per
factuur). De app leest het daarom in delen in en toont de voortgang.

Opnieuw inlezen mag: bestaande facturen worden bijgewerkt, niets wordt dubbel aangemaakt en een
betaling die al is vastgelegd blijft staan. Geïmporteerde facturen houden hun originele PDF tot je
ze bewerkt. Rompslomp houdt geen betalingen bij, dus na de import staan oude facturen open; markeer
ze in de lijst in één keer als betaald (selecteren → Markeer als betaald).

## Deploy

- Push naar `main` → GitHub Actions bouwt de images (`ghcr.io/robbertvdzon/facturatie-backend` en
  `-frontend`) en zet de nieuwe tag in `deploy/base/kustomization.yaml`; ArgoCD
  (`robberts-infrastructure/manifests/root-app/apps/facturatie-application.yaml`) rolt uit naar
  namespace `facturatie`.
- Geheimen: `secrets.env` (lokaal, niet in git; sjabloon `secrets.example.env`) →
  `deploy/seal-secrets.sh` → SealedSecrets in `deploy/base`.
- De frontend-build krijgt de OAuth-client-ID uit de repo-variabele `GOOGLE_CLIENT_ID`.
- In de Google Cloud Console moet `https://facturatie.vdzonsoftware.nl` bij de "Authorized
  JavaScript origins" van de OAuth-client "Robberts applicaties" staan.
