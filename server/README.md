# Serveur soloQ

Serveur de file d'attente classée (1v1) d'Age of Silicon. Go, bibliothèque standard seulement, indépendant de l'app et du moteur. Protocole et règles : [docs/SOLOQ.md](../docs/SOLOQ.md).

| Fichier | Rôle |
|---|---|
| `soloq/protocol.go` | messages |
| `soloq/server.go` | connexions, file, appariement, acceptation, résultats |
| `soloq/relay.go` | relais du trafic du jeu entre les deux joueurs (port 7481) |
| `soloq/store.go` | classements Elo, fichier JSON |
| `cmd/soloq-server` | le serveur |
| `cmd/soloq-bot` | un adversaire de test qui se met en file, accepte et déclare un résultat |

## Lancer

```bash
cd server
go run ./cmd/soloq-server -listen :7480 -relay :7481 -data ratings.json
```

Essayer seul sur le Mac : lancer le serveur, se connecter dans l'app (serveur `127.0.0.1:7480`), se mettre en file sur Rise of Rome, puis :

```bash
go run ./cmd/soloq-bot -name Bot -game aoe1-ror -outcome loss
```

Le bot accepte la partie et déclare une défaite 5 s après ; cliquer « I won » dans l'app fait passer à 1016.

Pour que le bot lance aussi sa propre copie du jeu (dans un deuxième préfixe Wine) et rejoigne la partie :

```bash
H2=/tmp/aos-home2   # dossier de données du bot, avec son préfixe et un lien vers le moteur
go run ./cmd/soloq-bot -name Bot -game aoe1-ror -outcome loss -on-ready \
  'sleep 20; AOS_HOME='"$H2"' bash <kit>/launch.sh lobby $SOLOQ_GAME "<dossier du jeu>" $SOLOQ_ROLE $SOLOQ_SESSION $SOLOQ_NAME - $SOLOQ_RELAY $SOLOQ_PEER'
```

Le bot déclare son résultat quand son jeu se ferme.

## Tests

```bash
cd server && go test -race ./...
```

## Sur un VPS

```bash
GOOS=linux GOARCH=amd64 go build -o soloq-server ./cmd/soloq-server
```

Puis le lancer en service (systemd) avec les ports 7480/TCP (file) et 7481/TCP (relais) ouverts, et mettre `<ip-du-vps>:7480` dans le champ SERVER de l'app.
