# gitops-devspaces

OpenShift Dev Spaces per Argo CD (App of Apps) für zwei Umgebungen:
**test** (test-Cluster) und **prod** (prod-1 und prod-2 – beide identisch).

```
gitops-devspaces/
├── root-apps/
│   ├── test.yaml            ← auf dem test-Cluster:  oc apply -f root-apps/test.yaml
│   └── prod.yaml            ← auf prod-1 UND prod-2: oc apply -f root-apps/prod.yaml
├── apps/
│   ├── test/                ← synct root-apps/test.yaml (Apps zeigen auf overlays/test)
│   └── prod/                ← synct root-apps/prod.yaml (Apps zeigen auf overlays/prod)
├── operator/                Subscription des Operators
├── platform/                CheCluster, CA-Bundle
├── user-config/             Maven/npm-Konfig für alle Workspaces
├── openvsx/                 eigene Open-VSX-Registry (base/extensions.txt = Liste)
│   ├── base/                ← der gemeinsame Stand für ALLE Umgebungen
│   └── overlays/
│       ├── test/            ← neue Änderungen zuerst hier
│       └── prod/            ← normalerweise leer
└── manual/                  NICHT gesynct: OAuth-Secret, einmal pro Cluster per Hand
```

Jede App (`operator`, `platform`, `user-config`, `openvsx`) ist gleich
aufgebaut: `base/` + `overlays/test` + `overlays/prod`. Alles landet im
Namespace `devspaces`.

## Das Konzept: erst test, dann prod

```
            base/  ──────────────┬──────────────────┐
                                 │                  │
     overlays/test (+ Neues)     │      overlays/prod (meist leer)
              │                  │                  │
          test-Cluster           │          prod-1 + prod-2
```

**Eine neue Änderung ausrollen:**

1. **Merge-Request 1 – nur test:** Änderung in `<app>/overlays/test/`
   eintragen (Patch, neues Image-Tag oder zusätzliche Datei – Beispiele stehen
   als Kommentar in jeder Overlay-Datei). Merge → nur der test-Cluster
   bekommt sie. prod bleibt unverändert.
2. Auf test prüfen.
3. **Merge-Request 2 – Promotion nach prod:** Änderung nach `<app>/base/`
   übernehmen und aus `overlays/test/` wieder entfernen. Merge → prod-1 und
   prod-2 bekommen sie (test hat sie ja schon, dort ändert sich nichts).

So ist `overlays/test` im Normalzustand leer, und `base/` ist immer der
Stand von prod. Ein Blick in `overlays/test` zeigt jederzeit, was gerade
„in Erprobung“ ist.

**Kleine, risikolose Änderungen** (z. B. Tippfehler im Kommentar, neue
Extension, die ihr schon kennt) können natürlich direkt nach `base/`.

**`overlays/prod`** ist nur für dauerhafte Unterschiede, die auf test nicht
gelten sollen (z. B. mehr Ressourcen auf prod).

## Einrichtung (pro Cluster einmal)

Vorher vom OpenShift-Team: Namespace `devspaces` labeln mit
`argocd.argoproj.io/managed-by: team-aap-gitops`.

```bash
oc login <test-cluster>   && oc apply -f root-apps/test.yaml
oc login <prod-1-cluster> && oc apply -f root-apps/prod.yaml
oc login <prod-2-cluster> && oc apply -f root-apps/prod.yaml
# OAuth-Secret auf jedem Cluster: siehe manual/gitlab-oauth-secret.example.yaml
```

## Platzhalter ersetzen

| Platzhalter | Wo | Was |
|---|---|---|
| `https://git.example.com/team-aap/gitops-devspaces.git` | `root-apps/*`, `apps/*/*` | eure Repo-URL |
| `team-aap-gitops` | `root-apps/*`, `apps/*/*` | Namespace deiner Argo-CD-Instanz |
| `PLATZHALTER-secret-store` | `openvsx/base/secrets.yaml` | euer SecretStore (External Secrets) |
| Werte in `operator/base/subscription.yaml` | | aus eurer bestehenden Subscription übernehmen (`oc get subscription -n devspaces -o yaml`) |
| CA-Zertifikat, Nexus-URLs | `platform/base/ca-bundle.yaml`, `user-config/base/*` | eure Werte |
| Image-Tag `openvsx-rhel9:3.28` | `openvsx/base/openvsx-server.yaml`, `openvsx/base/job-publish-extensions.yaml` | passend zu eurer Dev-Spaces-Version |

## Wo ändere ich was? (Ziel: `base/`, zum Testen erst `overlays/test/`)

| Ich will …                              | Datei in `base/` |
|-----------------------------------------|------------------|
| Dev-Spaces-Einstellung ändern           | `platform/base/checluster.yaml` |
| Maven/npm-Konfig für alle Entwickler*   | `user-config/base/...` |
| Extension erlauben / neue Version       | `openvsx/base/extensions.txt` (Zeile ergänzen) |
| Update-Kanal des Operators              | `operator/base/subscription.yaml` |
| Open-VSX-Server updaten                 | Image-Tag (zum Testen: `images:` in `openvsx/overlays/test/`) |
| neue Datei für eine App                 | in `<app>/base/` legen + in dessen `kustomization.yaml` eintragen |
| neue App                                | neuer Ordner (`base/` + `overlays/test|prod`) + je eine Datei in `apps/test/` und `apps/prod/` |

\* startet laufende Workspaces neu. Automatischer Sync daher nur außerhalb
Mo–Fr 07–18 Uhr (Sync-Window im AppProject), manueller Sync geht immer.

`apps/test/` und `apps/prod/` sind bis auf `overlays/test` ↔ `overlays/prod`
im Pfad identisch. Änderst du dort etwas (z. B. Sync-Optionen), gilt dasselbe
Prinzip: erst `apps/test/`, dann `apps/prod/`.

## Updates von Dev Spaces (Operator)

- **Patch-Updates:** OLM legt einen InstallPlan an, der wegen
  `installPlanApproval: Manual` auf Freigabe wartet. Freigabe wie bisher in
  der Konsole – erst test, dann prod-1 und prod-2.
- **Kanalwechsel:** erst per Patch in `operator/overlays/test/`, dann in
  `operator/base/subscription.yaml`.
- Erst Operator updaten, danach neue Felder im CheCluster nutzen.
- Nicht mehr in der Konsole an der Subscription ändern – Argo CD setzt sie
  sonst zurück. InstallPlan freigeben ist okay.

## Open-VSX-Registry (openvsx/)

Jeder Cluster hat seine eigene Registry im Namespace `devspaces`
(Ressourcen beginnen mit `openvsx-`). Dev Spaces nutzt sie cluster-intern:
`openVSXURL: http://openvsx-server.devspaces.svc:8080`. Grundlage ist
`deploy/openshift/openvsx-deployment-no-es.yml` aus
https://github.com/eclipse-openvsx/openvsx, für GitOps angepasst.

Beim Sync: Datenbank und Server starten → Job `openvsx-create-pat` legt den
Publish-User an → Job `openvsx-publish-extensions` veröffentlicht alles aus
`extensions.txt`, was noch fehlt. Logs:
`oc logs job/openvsx-publish-extensions -n devspaces`

- Zeile löschen entfernt eine Extension NICHT aus der Registry. Dafür:
  `oc exec -n devspaces deploy/openvsx-server -- ovsx delete <publisher>.<name>`
- Der Job lädt von open-vsx.org. Ohne Internet: URLs auf internen Mirror
  umstellen; mit Proxy: `HTTPS_PROXY` im Job setzen.
- Argo CD löscht die Daten (PVCs) nie automatisch. Gehen sie verloren, baut
  der Job alles aus der Liste neu auf.
- Ab Dev Spaces 3.32 kann der Operator selbst eine Registry aufbauen – die
  muss aus sein (siehe Kommentar in `platform/base/checluster.yaml`).
- NetworkPolicies: Workspaces (User-Namespaces) müssen `devspaces` Port 8080
  erreichen.

## Vor dem ersten Einsatz prüfen

```bash
oc kustomize platform/overlays/test
oc kustomize openvsx/overlays/prod
```

## Optional: Health-Check für den CheCluster

Damit Argo CD erst „Healthy“ meldet, wenn Dev Spaces wirklich läuft, kann das
OpenShift-Team im `ArgoCD`-Objekt deiner Instanz eintragen:

```yaml
spec:
  resourceHealthChecks:
    - group: org.eclipse.che
      kind: CheCluster
      check: |
        hs = {}
        if obj.status ~= nil and obj.status.chePhase == "Active" then
          hs.status = "Healthy"
          hs.message = "Dev Spaces ist aktiv"
          return hs
        end
        hs.status = "Progressing"
        hs.message = "Warte auf Dev Spaces"
        return hs
```
