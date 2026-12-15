// soloq-server : serveur de file d'attente classée d'Age of Silicon.
//
//	soloq-server -listen :7480 -data ratings.json
package main

import (
	"flag"
	"log"
	"net"

	"github.com/enzo69006/ageofsilicon/server/soloq"
)

func main() {
	listen := flag.String("listen", ":7480", "adresse d'écoute TCP")
	data := flag.String("data", "ratings.json", "fichier des classements (vide : en mémoire)")
	relay := flag.String("relay", "", "port à part pour le relais du jeu (vide : sur le port de la file)")
	flag.Parse()

	store, err := soloq.OpenStore(*data)
	if err != nil {
		log.Fatalf("classements : %v", err)
	}
	l, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatal(err)
	}
	srv := soloq.New(store)
	srv.RelayPort = l.Addr().(*net.TCPAddr).Port
	if *relay != "" {
		rl, err := net.Listen("tcp", *relay)
		if err != nil {
			log.Fatal(err)
		}
		srv.RelayPort = rl.Addr().(*net.TCPAddr).Port
		log.Printf("relais du jeu en écoute sur %s", rl.Addr())
		go func() { log.Fatal(srv.ServeRelay(rl)) }()
	}
	log.Printf("soloQ en écoute sur %s (protocole v%d)", l.Addr(), soloq.ProtocolVersion)
	log.Fatal(srv.Serve(l))
}
