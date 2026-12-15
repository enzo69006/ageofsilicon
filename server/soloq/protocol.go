// Package soloq est le serveur de file d'attente classée (soloQ) d'Age of Silicon.
//
// Protocole : une connexion TCP, un objet JSON par ligne dans chaque sens.
// Le détail est dans docs/SOLOQ.md à la racine du dépôt.
package soloq

// ProtocolVersion est la version du protocole annoncée dans "hello".
const ProtocolVersion = 1

// Msg est un message dans un sens ou dans l'autre ; seuls les champs utiles
// au type sont remplis.
type Msg struct {
	Type string `json:"type"`

	// hello
	V     int    `json:"v,omitempty"`
	Name  string `json:"name,omitempty"`
	LanIP string `json:"lan_ip,omitempty"`

	// queue
	Game   string `json:"game,omitempty"`
	HostOK bool   `json:"host_ok,omitempty"`

	// welcome / rated
	Ratings map[string]Record `json:"ratings,omitempty"`

	// queued / status
	InQueue int `json:"in_queue,omitempty"`
	Waited  int `json:"waited,omitempty"` // secondes
	Online  int `json:"online,omitempty"`

	// match_found / match_ready / result / rated
	Match    string    `json:"match,omitempty"`
	Opponent *Opponent `json:"opponent,omitempty"`
	Timeout  int       `json:"timeout,omitempty"` // secondes pour accepter
	Role     string    `json:"role,omitempty"`    // "host" ou "join"
	HostIP   string    `json:"host_ip,omitempty"`
	Session  string    `json:"session,omitempty"` // GUID DirectPlay de la partie, {…}
	Relay    int       `json:"relay,omitempty"`   // port du relais sur le même hôte (0 : pas de relais)
	Peer     int       `json:"peer,omitempty"`    // numéro de pair dans le relais (1 = hôte)
	Outcome  string    `json:"outcome,omitempty"` // "win" ou "loss"
	Rating   int       `json:"rating,omitempty"`
	Delta    int       `json:"delta,omitempty"`
	Auto     bool      `json:"auto,omitempty"` // résultat lu dans le jeu, pas déclaré

	// match_cancelled / error
	Reason  string `json:"reason,omitempty"`
	Message string `json:"message,omitempty"`
}

// Opponent décrit l'adversaire proposé.
type Opponent struct {
	Name   string `json:"name"`
	Rating int    `json:"rating"`
}
