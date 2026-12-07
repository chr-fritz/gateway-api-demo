# Gateway API Demo: gRPC mit Envoy Gateway

Live-Demo zum Talk „Was die Kubernetes Gateway API in der Praxis wirklich bringt“.
Zwei gRPC-Services hinter einem Gateway, in zwei Akten von je etwa 2:30:

1. **Authentifizierung:** `GRPCRoute a` bekommt live eine Envoy-Gateway-`SecurityPolicy` mit JWT-Validierung.
   Ohne Token antwortet das Gateway mit `Unauthenticated`. Mit einem Token von Keycloak (Client Credentials) geht der Call durch.
2. **A/B-Routing:** `GRPCRoute b` verteilt Calls 80/20 auf `b-v1` und `b-v2`.
   Der Metadaten-Header `x-variant: b` führt immer zu `b-v2`.

```
Laptop                                     Colima k3s (Profil gateway-api-demo)
grpcurl / curl ──<colima-ip>:30080──▶ Envoy Gateway v1.10 (Gateway "demo", HTTP-Listener, h2c)
                 a.demo.local        ├─ GRPCRoute a ──[SecurityPolicy jwt]──▶ echo-a
                 b.demo.local        ├─ GRPCRoute b ──▶ 80 % echo-b-v1 / 20 % echo-b-v2, x-variant: b ──▶ echo-b-v2
                 keycloak.demo.local └─ HTTPRoute ───▶ Keycloak (Dev-Mode, Realm demo, Client demo-cli)
```

Alle Backends sind der gRPC-Echo-Server aus den Conformance-Tests der Gateway API (`registry.k8s.io/gateway-api/echo-basic`).
Er antwortet mit seinem `SERVICE_NAME` und Pod-Namen. Daran sieht man, welches Backend geantwortet hat.

## Voraussetzungen

- macOS mit [Colima](https://github.com/abiosoft/colima) ≥ 0.10 und dem Docker-CLI
- `kubectl`, `helm`, `grpcurl`, `jq`, `nc`
- für die Aufnahme: `asciinema` ≥ 3
- etwa 4 CPU und 6 GiB RAM frei für die VM, Port 6443 auf dem Mac frei

```sh
brew install colima docker kubectl helm grpcurl jq asciinema
```

Die Demo legt ein eigenes Colima-Profil `gateway-api-demo` an und lässt andere Profile unberührt.
Sie braucht keine Einträge in `/etc/hosts`, weil `grpcurl -authority` und `curl -H Host:` den Hostnamen setzen.

## Ablauf

| Befehl | Wann | Was passiert |
|---|---|---|
| `make up` | am Abend vorher | startet Colima mit k3s, lädt alle Images vor, installiert Envoy Gateway v1.10.0 per Helm, Keycloak, Gateway, Services und Grundrouten |
| `make check` | direkt vor dem Talk | Preflight mit grün oder rot: Gateway erreichbar, Pods und Routen bereit, kein Restzustand eines Probelaufs, voller Auth-Pfad mit echtem Token, Route b auf v1; danach wieder Ausgangszustand. Akt 2 prüft `make test`. |
| `make demo` | auf der Bühne | das Ablaufskript; jeder Befehl wird angezeigt und läuft auf Tastendruck |
| `make reset` | nach einem Durchlauf | entfernt die SecurityPolicy, setzt Route b auf 100 % v1 und ruft `make check` auf |
| `make record` | nach Änderungen | nimmt die Fallback-Aufnahme neu auf |
| `make down` | danach | stoppt das Colima-Profil |

```sh
make up       # einmalig, dauert einige Minuten
make check    # muss GRÜN melden
make demo     # Taste drücken für den jeweils nächsten Schritt
make reset    # zurück zum Start von Akt 1
```

`DEMO_AUTO=1 make demo` läuft ohne Tastendruck durch.
`make test` führt die Akzeptanztests unter `tests/` gegen den laufenden Cluster aus.
Die Tests schalten dabei absichtlich Keycloak, Envoy und den Envoy-Gateway-Controller kurz ab.
Den Neuaufbau von null prüfen die Tests nicht. Dafür gibt es den Befehl `colima delete -f -p gateway-api-demo; make up && make check`.

## Auf der Bühne

- VPN ausschalten. Es leitet den Verkehr zur Colima-Adresse um.
- `make check` direkt vor dem Talk. Live nur bei **GRÜN**.
- Bei **ROT**: die Aufnahme abspielen, offline und ohne Cluster.

```sh
asciinema play -i 2 recording/demo.cast   # Leertaste pausiert
```

Das Skript wartet nach jedem `kubectl apply`, bis die Ressource `Accepted` meldet und ein unsichtbarer Probe-Call das neue Verhalten sieht.
Nach 30 s ohne Erfolg bricht es mit einer Meldung ab, damit auf der Bühne kein veralteter Zustand als Ergebnis erscheint.

## Aufbau des Repos

- `manifests/`: eine Kubernetes-Ressource pro Datei, benannt als `<name>-<kind>.yaml`
  - `base/`: Zustand nach `make up`, nach Komponente aufgeteilt: `namespaces/`, `gateway/` (GatewayClass, EnvoyProxy mit NodePort 30080, Gateway), `echo/`, `keycloak/` und `routes/` (Grundrouten)
  - `demo/`: was auf der Bühne angewendet wird, also `a-jwt-securitypolicy.yaml` und die A/B-Variante `b-grpcroute.yaml`
- `scripts/`: `up.sh`, `check.sh`, `demo.sh`, `reset.sh` und die gemeinsamen Helfer in `lib.sh`
- `proto/grpcecho.proto`: die Service-Definition des Echo-Servers, unverändert aus `kubernetes-sigs/gateway-api` v1.6.0 (`conformance/echo-basic/grpcecho.proto`), passend zum Image `echo-basic:v1.6.0`. grpcurl nutzt sie statt Reflection, damit die Fehlermeldung ohne Token vom eigentlichen Call kommt.
- `recording/demo.cast`: die Fallback-Aufnahme

## Bekannte Stolpersteine

- Das Colima-Template kann `k3sArgs: []` setzen. Dann läuft Traefik mit eigenen Gateway-API-CRDs (v1.3), die die Installation von Envoy Gateway blockieren.
  `make up` schaltet Traefik deshalb explizit ab.
- k3s v1.35 startet mit Colimas zufälligem API-Port in einer Crash-Schleife. `make up` setzt den Port deshalb fest auf 6443.
- Der `iss`-Claim des Tokens hängt am konfigurierten Keycloak-Hostnamen, nicht am Abrufweg.
  `KC_HOSTNAME` ist deshalb fest auf die cluster-interne Adresse gesetzt, über die auch Envoy die JWKS holt.

## Generalprobe

| Datum | Dauer mit Sprechen | Ziel |
|---|---|---|
| _offen_ | _offen_ | ≤ 5:00 |
