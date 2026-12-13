// soloq-bot : un adversaire de test. Il se met en file, accepte la partie,
// puis déclare le résultat demandé, pour essayer la soloQ seul.
//
//	soloq-bot -server 127.0.0.1:7480 -name Bot -game aoe1-ror -outcome loss
package main

import (
	"bufio"
	"encoding/json"
	"flag"
	"log"
	"net"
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
	flag.Parse()

	conn, err := net.Dial("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	enc := json.NewEncoder(conn)
	send := func(m soloq.Msg) {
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
			if *outcome != "none" {
				id := m.Match
				time.AfterFunc(*after, func() { send(soloq.Msg{Type: "result", Match: id, Outcome: *outcome}) })
			}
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
