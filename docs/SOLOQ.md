# SoloQ : file classée 1v1

La soloQ met deux joueurs seuls en face l'un de l'autre, à niveau proche, et tient un classement Elo par jeu. Trois morceaux, sans code partagé :

| Où | Quoi |
|---|---|
| [`server/`](../server/README.md) | le serveur de file (Go, sans dépendance) : appariement, acceptation, classement |
| `app/Sources/AgeOfSilicon/SoloQ*.swift` | le client dans l'app : connexion, file, partie trouvée, résultat |
| le moteur | `launch.sh lobby` : ouvre le jeu directement dans la partie (lobby DirectPlay, `engine/tools/aos-lobby.c`) |
| le jeu | la partie elle-même, en multijoueur TCP/IP DirectPlay : un joueur héberge, l'autre rejoint |

Le trafic du jeu passe par le **relais** du serveur, sur le même port que la file (les connexions du relais commencent par `AOSR1`) : un seul port à ouvrir chez l'hébergeur : chaque joueur n'ouvre qu'une connexion sortante, donc aucun port à ouvrir chez personne, et peu importe qui héberge. Côté jeu, c'est un fournisseur DirectPlay à nous (`engine/tools/aosrelay`), que le lobby choisit à la place de « TCP/IP ». `-relay :7481` lui donne en plus un port à part. Si `match_ready` n'a pas de `relay`, l'app se connecte directement à l'IP de l'hôte.

Pas de compte pour l'instant : un pseudo choisi dans l'app (gardé dans ses préférences), unique parmi les joueurs connectés. N'importe qui peut prendre le pseudo d'un autre quand celui-ci est hors ligne.

## Déroulé

1. L'app se connecte (`hello`) et reçoit les classements du joueur (`welcome`).
2. Le joueur choisit un jeu et se met en file (`queue`). Le serveur envoie l'état de la file toutes les 5 s (`status`).
3. Toutes les 250 ms, le serveur apparie, du plus ancien au plus récent dans la file, avec l'adversaire le plus proche en classement. L'écart permis est de 100 points, +5 par seconde d'attente, au plus 800.
4. Partie trouvée (`match_found`) : 20 s pour accepter. Qui refuse ou laisse passer le délai sort de la file ; l'autre y retourne à sa place.
5. Les deux ont accepté (`match_ready`) : l'hôte (celui qui crée la partie DirectPlay) est le plus ancien en file, ou celui qui a mis `host_ok` (l'app ne le met plus : avec le relais, ça ne change rien). L'adresse donnée est l'IP publique de l'hôte vue par le serveur, ou son IP locale si les deux joueurs ont la même IP publique (même réseau).
   Le serveur donne aussi aux deux un GUID de partie (`session`) : l'app lance aussitôt `launch.sh lobby`, qui ouvre le jeu chez l'hôte dans une partie créée avec ce GUID, et chez l'autre connecté à cette partie à l'adresse de l'hôte. Plus de menus à traverser.
6. Résultat automatique : le fournisseur du relais, chargé dans le jeu, intercepte `RGE_Player::set_game_status` (1 = victoire, 2 = défaite) et envoie au serveur (trame au pair 253 : « R <pseudo> <état> ») ce que voit le jeu. Les deux jeux calculent la même partie : s'ils sont d'accord, elle est classée ; si l'un ne dit rien pendant 30 s, on garde l'autre ; s'ils se contredisent, elle est contestée. Il faut connaître l'emplacement de cette fonction dans l'exécutable (table du fournisseur, par horodatage PE).
7. Sinon, après la partie, chacun déclare `win` ou `loss`. Si les deux déclarations concordent, le classement change (Elo, K = 32) ; sinon la partie est contestée et ne compte pas. Les déclarations restent possibles 6 h, même après une reconnexion.

## Protocole

TCP, port 7480 par défaut. Un objet JSON par ligne (`\n`) dans chaque sens, champ `type` obligatoire. Le client envoie `ping` toutes les 30 s ; sans message pendant 90 s, le serveur coupe.

### Client → serveur

| type | champs | rôle |
|---|---|---|
| `hello` | `v` (1), `name`, `lan_ip` (facultatif) | s'identifier ; premier message |
| `queue` | `game` (id du catalogue, ex. `aoe1-ror`), `host_ok` | se mettre en file |
| `leave` | | quitter la file |
| `accept` / `decline` | `match` | répondre à une partie trouvée |
| `result` | `match`, `outcome` (`win` ou `loss`) | déclarer le résultat |
| `ping` | | rester connecté |

### Serveur → client

| type | champs | sens |
|---|---|---|
| `welcome` | `name`, `ratings` (jeu → `{rating, wins, losses}`), `online` | connecté |
| `queued` | `game`, `in_queue`, `waited` (s), `online` | en file |
| `status` | idem | état de la file, toutes les 5 s |
| `left` | | sorti de la file |
| `match_found` | `match`, `game`, `opponent` (`{name, rating}`), `timeout` (s) | partie trouvée, à accepter |
| `match_cancelled` | `match`, `reason` | `declined`, `timeout` (pour soi) ; `opponent_declined`, `opponent_timeout`, `opponent_disconnected` (suivi de `queued`) |
| `match_ready` | `match`, `game`, `role` (`host` / `join`), `host_ip`, `session` (GUID `{…}`), `relay` (port, 0 = pas de relais), `peer` (1 = hôte, 2 = l'autre), `opponent` | les deux ont accepté |
| `result_pending` | `match` | résultat reçu, en attente de l'adversaire |
| `rated` | `match`, `game`, `rating`, `delta`, `auto` (résultat lu dans le jeu), `ratings` | partie classée |
| `disputed` | `match`, `message` | déclarations contradictoires, partie non classée |
| `pong` | | réponse à `ping` |
| `error` | `message`, `reason` (facultatif) | avec `reason` (`version`, `bad_name`, `name_taken`), le serveur ferme la connexion |

Pseudo : 2 à 16 caractères `A-Z a-z 0-9 _ -`, sans tenir compte de la casse.

## Relais du jeu

TCP, port `relay` de `match_ready` (celui de la file, sauf `-relay`), sur le même hôte que le serveur. Le fournisseur `aosrelay.dll` envoie une ligne `AOSR1 <session> <peer>\n` et reçoit `OK\n` (ou `ERR …`). Ensuite, dans les deux sens, des trames `[longueur u32 little-endian][pair u8][données]` : à l'envoi, le pair de destination (0 = tous les autres) ; à la réception, le pair d'origine. Les données sont les messages DirectPlay, précédés de l'en-tête du fournisseur (`AOSR` + pair d'origine, 8 octets). Le serveur garde ce qui arrive pour un pair pas encore connecté (1 Mo au plus), et compte le trafic de chacun (base du futur résultat automatique).

## Réseau du jeu (DirectPlay)

Age of Empires et Rise of Rome jouent en ligne par DirectPlay (« Internet TCP/IP Connection For DirectPlay »). L'hôte doit recevoir **TCP et UDP 47624** et **TCP et UDP 2300 à 2400** (redirection de ports sur la box). Entre deux Mac du même réseau, rien à ouvrir.

Le DirectPlay de Wine ne sait pas créer de partie TCP/IP (`dpwsockx` : « session creation is not yet supported ») et son lancement par lobby n'ouvre pas la connexion. Le moteur installe donc, comme le verbe `directplay` de winetricks, les DLL DirectPlay de Microsoft tirées du redistribuable DirectX de février 2010 (`setup-prefix.sh directplay`, fait automatiquement au premier `launch.sh lobby`).

Vérifié le 14/12 sur le Mac d'Enzo : Rise of Rome s'ouvre directement dans l'écran « Partie Multijoueur », en hôte. Le côté « rejoindre » reste à essayer avec un deuxième ordinateur.

Le lanceur enregistre le jeu auprès de DirectPlay sous un GUID propre à Age of Silicon (réglage `LOBBY_APP_GUID` pour essayer le GUID d'origine du jeu).
