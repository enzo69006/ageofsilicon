// soloq-bot : un adversaire de test. Il se met en file, accepte la partie,
// puis déclare le résultat demandé, pour essayer la soloQ seul.
//
//	soloq-bot -server 127.0.0.1:7480 -name Bot -game aoe1-ror -outcome loss
//
// Avec -on-ready, il lance une commande quand la partie est prête (par exemple
// une deuxième copie du jeu qui rejoint la partie) avec SOLOQ_ROLE,
// SOLOQ_SESSION, SOLOQ_HOST_IP, SOLOQ_NAME, SOLOQ_GAME, SOLOQ_RELAY (hôte:port,
// vide sans relais) et SOLOQ_PEER dans l'environnement, et ne
// déclare le résultat qu'une fois cette commande terminée.
package main

import (
	"bufio"
	"encoding/json"
	"flag"
	"log"
	"net"
	"os"
	"os/exec"
	"strconv"
	"sync"
	"time"

	"github.com/enzo69006/ageofsilicon/server/soloq"
)

func main() {
	addr := flag.String("server", "127.0.0.1:7480", "serveur soloQ")
	name := flag.String("name", "Bot", "pseudo")
	game := flag.String("game", "aoe1-ror", "id du jeu")
	outcome := flag.String("outcome", "loss", "résultat déclaré : win, loss ou none")
	host := flag.Bool("host", false, "accepte d'héberger")
	after := flag.Duration("after", 5*time.Second, "délai avant de déclarer le résultat")
	onReady := flag.String("on-ready", "", "commande (sh -c) lancée quand la partie est prête")
	flag.Parse()

	conn, err := net.Dial("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	enc := json.NewEncoder(conn)
	var mu sync.Mutex
	send := func(m soloq.Msg) {
		mu.Lock()
		defer mu.Unlock()
		if err := enc.Encode(m); err != nil {
			log.Fatal(err)
		}
	}
	send(soloq.Msg{Type: "hello", V: soloq.ProtocolVersion, Name: *name})
	go func() {
		for range time.Tick(30 * time.Second) {
			send(soloq.Msg{Type: "ping"})
		}
	}()

	sc := bufio.NewScanner(conn)
	for sc.Scan() {
		var m soloq.Msg
		if json.Unmarshal(sc.Bytes(), &m) != nil {
			continue
		}
		log.Printf("<- %s", sc.Text())
		switch m.Type {
		case "welcome":
			send(soloq.Msg{Type: "queue", Game: *game, HostOK: *host})
		case "match_found":
			send(soloq.Msg{Type: "accept", Match: m.Match})
		case "match_ready":
			m := m
			go func() {
				if *onReady != "" {
					cmd := exec.Command("sh", "-c", *onReady)
					relay := ""
					if m.Relay > 0 {
						host, _, _ := net.SplitHostPort(*addr)
						relay = net.JoinHostPort(host, strconv.Itoa(m.Relay))
					}
					cmd.Env = append(os.Environ(), "SOLOQ_ROLE="+m.Role, "SOLOQ_SESSION="+m.Session,
						"SOLOQ_HOST_IP="+m.HostIP, "SOLOQ_NAME="+*name, "SOLOQ_GAME="+m.Game,
						"SOLOQ_RELAY="+relay, "SOLOQ_PEER="+strconv.Itoa(m.Peer))
					cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
					log.Printf("lance : %s", *onReady)
					if err := cmd.Run(); err != nil {
						log.Printf("commande : %v", err)
					}
				}
				if *outcome != "none" {
					time.Sleep(*after)
					send(soloq.Msg{Type: "result", Match: m.Match, Outcome: *outcome})
				}
			}()
		case "rated", "disputed":
			send(soloq.Msg{Type: "queue", Game: *game, HostOK: *host})
		case "error":
			if m.Reason != "" {
				log.Fatalf("refusé : %s", m.Message)
			}
		}
	}
	log.Print("déconnecté")
}
