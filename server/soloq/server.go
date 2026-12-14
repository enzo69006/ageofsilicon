package soloq

import (
	"bufio"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

// Réglages de la file. Variables (et non constantes) pour que les tests
// puissent les raccourcir.
var (
	AcceptTimeout  = 20 * time.Second // pour accepter une partie trouvée
	StatusInterval = 5 * time.Second  // état de la file envoyé aux joueurs
	IdleTimeout    = 90 * time.Second // sans message (le client envoie ping)
	MatchLifetime  = 6 * time.Hour    // délai pour déclarer le résultat
)

var (
	nameRe = regexp.MustCompile(`^[A-Za-z0-9_\-]{2,16}$`)
	gameRe = regexp.MustCompile(`^[a-z0-9\-]{1,32}$`)
)

// RatingWindow est l'écart de classement accepté après avoir attendu waited :
// 100 points au départ, +5 par seconde, au plus 800.
func RatingWindow(waited time.Duration) int {
	w := 100 + 5*int(waited/time.Second)
	if w > 800 {
		w = 800
	}
	return w
}

type client struct {
	conn  net.Conn
	out   chan Msg
	name  string
	ip    string // adresse publique vue par le serveur
	lanIP string // adresse locale annoncée par le client

	game     string // file où il attend ("" = pas en file)
	queuedAt time.Time
	hostOK   bool
	pending  *match // partie trouvée en attente d'acceptation
}

type match struct {
	id       string
	game     string
	names    [2]string
	players  [2]*client // pendant l'acceptation seulement
	queued   [2]time.Time
	hostOK   [2]bool
	accepted [2]bool
	deadline time.Time
	ready    bool
	done     bool
	reports  [2]string
	created  time.Time

	session string      // GUID DirectPlay de la partie
	auto    [2]int      // vainqueur vu par le jeu de chaque joueur (index+1, 0 = rien encore)
	autoAt  time.Time   // premier résultat automatique reçu
	host    int         // index (0 ou 1) de celui qui crée la partie : pair 1 du relais
	relay   *relayMatch // trafic du jeu relayé (relay.go)
}

func (m *match) index(name string) int {
	for i, n := range m.names {
		if strings.EqualFold(n, name) {
			return i
		}
	}
	return -1
}

// Server est le serveur soloQ.
type Server struct {
	store *Store
	now   func() time.Time

	mu         sync.Mutex
	clients    map[string]*client // pseudo en minuscules
	matches    map[string]*match
	lastStatus time.Time

	// RelayPort est le port du relais annoncé aux joueurs (0 : pas de relais).
	RelayPort int
}

// New crée un serveur sur ce stockage de classements.
func New(store *Store) *Server {
	return &Server{store: store, now: time.Now,
		clients: map[string]*client{}, matches: map[string]*match{}}
}

// Serve accepte les connexions et fait tourner la file jusqu'à la fermeture de l.
func (s *Server) Serve(l net.Listener) error {
	stop := make(chan struct{})
	defer close(stop)
	go func() {
		t := time.NewTicker(time.Second / 4)
		defer t.Stop()
		for {
			select {
			case <-t.C:
				s.Tick()
			case <-stop:
				return
			}
		}
	}()
	for {
		conn, err := l.Accept()
		if err != nil {
			return err
		}
		go s.route(conn)
	}
}

// route sert, sur le même port, la file (JSON) et le relais du jeu (« AOSR1 … ») :
// un seul port à ouvrir chez l'hébergeur.
func (s *Server) route(conn net.Conn) {
	r := bufio.NewReaderSize(conn, 64<<10)
	conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	head, err := r.Peek(5)
	if err != nil {
		conn.Close()
		return
	}
	conn.SetReadDeadline(time.Time{})
	if string(head) == "AOSR1" {
		s.handleRelay(conn, r)
		return
	}
	s.handleReader(conn, r)
}

func (s *Server) handle(conn net.Conn) { s.handleReader(conn, conn) }

func (s *Server) handleReader(conn net.Conn, in io.Reader) {
	c := &client{conn: conn, out: make(chan Msg, 64)}
	if a, ok := conn.RemoteAddr().(*net.TCPAddr); ok {
		c.ip = a.IP.String()
	}
	go func() {
		enc := json.NewEncoder(conn)
		for m := range c.out {
			conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if enc.Encode(m) != nil {
				conn.Close()
			}
		}
		conn.Close()
	}()
	defer func() {
		s.disconnect(c)
		close(c.out)
	}()

	sc := bufio.NewScanner(in)
	sc.Buffer(make([]byte, 4096), 4096)
	for {
		conn.SetReadDeadline(time.Now().Add(IdleTimeout))
		if !sc.Scan() {
			return
		}
		var m Msg
		if err := json.Unmarshal(sc.Bytes(), &m); err != nil {
			s.send(c, Msg{Type: "error", Message: "bad json"})
			continue
		}
		if !s.dispatch(c, m) {
			return
		}
	}
}

// send ne bloque jamais : un client qui ne lit plus est coupé.
func (s *Server) send(c *client, m Msg) {
	select {
	case c.out <- m:
	default:
		c.conn.Close()
	}
}

func (s *Server) sendTo(name string, m Msg) {
	if c := s.clients[strings.ToLower(name)]; c != nil {
		s.send(c, m)
	}
}

// dispatch traite un message ; false ferme la connexion.
func (s *Server) dispatch(c *client, m Msg) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.name == "" && m.Type != "hello" && m.Type != "ping" {
		s.send(c, Msg{Type: "error", Message: "send hello first"})
		return true
	}
	switch m.Type {
	case "ping":
		s.send(c, Msg{Type: "pong"})
	case "hello":
		if c.name != "" {
			s.send(c, Msg{Type: "error", Message: "already identified"})
			return true
		}
		if m.V != ProtocolVersion {
			s.send(c, Msg{Type: "error", Reason: "version", Message: "protocol version not supported, update the app"})
			return false
		}
		if !nameRe.MatchString(m.Name) {
			s.send(c, Msg{Type: "error", Reason: "bad_name", Message: "name: 2 to 16 letters, digits, - or _"})
			return false
		}
		if s.clients[strings.ToLower(m.Name)] != nil {
			s.send(c, Msg{Type: "error", Reason: "name_taken", Message: "this name is already online"})
			return false
		}
		c.name = m.Name
		if ip := net.ParseIP(m.LanIP); ip != nil {
			c.lanIP = ip.String()
		}
		s.clients[strings.ToLower(c.name)] = c
		s.send(c, Msg{Type: "welcome", Name: c.name, Ratings: s.store.All(c.name), Online: len(s.clients)})
		log.Printf("hello %s (%s)", c.name, c.ip)
	case "queue":
		if c.pending != nil {
			s.send(c, Msg{Type: "error", Message: "a match is waiting for your answer"})
			return true
		}
		if !gameRe.MatchString(m.Game) {
			s.send(c, Msg{Type: "error", Message: "unknown game"})
			return true
		}
		c.game, c.queuedAt, c.hostOK = m.Game, s.now(), m.HostOK
		s.send(c, s.queueStatus("queued", c))
	case "leave":
		c.game = ""
		s.send(c, Msg{Type: "left"})
	case "accept", "decline":
		mt := c.pending
		if mt == nil || mt.id != m.Match {
			s.send(c, Msg{Type: "error", Message: "no such match"})
			return true
		}
		i := mt.index(c.name)
		if m.Type == "decline" {
			s.cancel(mt, only(i), "declined")
		} else {
			mt.accepted[i] = true
			if mt.accepted[0] && mt.accepted[1] {
				s.start(mt)
			}
		}
	case "result":
		s.result(c, m)
	default:
		s.send(c, Msg{Type: "error", Message: "unknown message " + m.Type})
	}
	return true
}

func (s *Server) disconnect(c *client) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.name == "" || s.clients[strings.ToLower(c.name)] != c {
		return
	}
	if c.pending != nil {
		s.cancel(c.pending, only(c.pending.index(c.name)), "disconnected")
	}
	delete(s.clients, strings.ToLower(c.name))
	log.Printf("bye %s", c.name)
}

func (s *Server) queueSize(game string) int {
	n := 0
	for _, o := range s.clients {
		if o.game == game {
			n++
		}
	}
	return n
}

func (s *Server) queueStatus(typ string, c *client) Msg {
	return Msg{Type: typ, Game: c.game, InQueue: s.queueSize(c.game),
		Waited: int(s.now().Sub(c.queuedAt) / time.Second), Online: len(s.clients)}
}

// Tick fait avancer la file : délais d'acceptation, appariements, état.
func (s *Server) Tick() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()

	for id, m := range s.matches {
		if m.ready && !m.done && !m.autoAt.IsZero() && now.Sub(m.autoAt) >= AutoGrace {
			w := m.auto[0]
			if w == 0 {
				w = m.auto[1]
			}
			s.rate(m, w-1, true)
		}
		switch {
		case !m.ready && !m.done && now.After(m.deadline):
			s.cancel(m, [2]bool{!m.accepted[0], !m.accepted[1]}, "timeout")
		case now.Sub(m.created) > MatchLifetime || (m.done && now.Sub(m.created) > time.Hour):
			delete(s.matches, id)
		}
	}

	s.pair(now)

	if now.Sub(s.lastStatus) >= StatusInterval {
		s.lastStatus = now
		for _, c := range s.clients {
			if c.game != "" {
				s.send(c, s.queueStatus("status", c))
			}
		}
	}
}

// pair apparie les joueurs de chaque file, du plus ancien au plus récent, avec
// l'adversaire le plus proche en classement dans la fenêtre permise.
func (s *Server) pair(now time.Time) {
	byGame := map[string][]*client{}
	for _, c := range s.clients {
		if c.game != "" && c.pending == nil {
			byGame[c.game] = append(byGame[c.game], c)
		}
	}
	for game, q := range byGame {
		sort.Slice(q, func(i, j int) bool { return q[i].queuedAt.Before(q[j].queuedAt) })
		taken := make([]bool, len(q))
		for i, a := range q {
			if taken[i] {
				continue
			}
			ra := s.store.Get(game, a.name).Rating
			best, bestDiff := -1, 0
			for j := i + 1; j < len(q); j++ {
				if taken[j] {
					continue
				}
				diff := abs(ra - s.store.Get(game, q[j].name).Rating)
				win := max(RatingWindow(now.Sub(a.queuedAt)), RatingWindow(now.Sub(q[j].queuedAt)))
				if diff <= win && (best < 0 || diff < bestDiff) {
					best, bestDiff = j, diff
				}
			}
			if best >= 0 {
				taken[i], taken[best] = true, true
				s.found(game, a, q[best], now)
			}
		}
	}
}

func (s *Server) found(game string, a, b *client, now time.Time) {
	m := &match{id: newID(), game: game, names: [2]string{a.name, b.name},
		players: [2]*client{a, b}, queued: [2]time.Time{a.queuedAt, b.queuedAt},
		hostOK: [2]bool{a.hostOK, b.hostOK}, deadline: now.Add(AcceptTimeout), created: now}
	s.matches[m.id] = m
	for i, c := range m.players {
		o := m.players[1-i]
		c.game, c.pending = "", m
		s.send(c, Msg{Type: "match_found", Match: m.id, Game: game, Timeout: int(AcceptTimeout / time.Second),
			Opponent: &Opponent{Name: o.name, Rating: s.store.Get(game, o.name).Rating}})
	}
	log.Printf("match %s %s: %s vs %s", m.id, game, a.name, b.name)
}

func only(i int) (d [2]bool) { d[i] = true; return }

// cancel annule une partie pas encore acceptée par les deux : les joueurs
// fautifs (refus, délai dépassé, déconnexion) sortent de la file, l'autre y
// retourne à sa place d'origine.
func (s *Server) cancel(m *match, drop [2]bool, reason string) {
	m.done = true
	for j, c := range m.players {
		c.pending = nil
		if drop[j] {
			if reason != "disconnected" {
				s.send(c, Msg{Type: "match_cancelled", Match: m.id, Reason: reason})
			}
			continue
		}
		s.send(c, Msg{Type: "match_cancelled", Match: m.id, Reason: "opponent_" + reason})
		c.game, c.queuedAt, c.hostOK = m.game, m.queued[j], m.hostOK[j]
		s.send(c, s.queueStatus("queued", c))
	}
	m.players = [2]*client{}
}

// start lance une partie acceptée par les deux : l'un héberge la partie
// (DirectPlay, TCP/IP), l'autre la rejoint à l'adresse donnée.
func (s *Server) start(m *match) {
	m.ready = true
	host := 0
	if !m.hostOK[0] && m.hostOK[1] {
		host = 1
	}
	h, j := m.players[host], m.players[1-host]
	hostIP := h.ip
	if h.ip == j.ip && h.lanIP != "" {
		hostIP = h.lanIP // même réseau (même adresse publique) : adresse locale
	}
	m.session, m.host = newGUID(), host
	for i, c := range m.players {
		o := m.players[1-i]
		role := "join"
		if i == host {
			role = "host"
		}
		c.pending = nil
		s.send(c, Msg{Type: "match_ready", Match: m.id, Game: m.game, Role: role, HostIP: hostIP, Session: m.session,
			Relay: s.RelayPort, Peer: peerOf(i, host),
			Opponent: &Opponent{Name: o.name, Rating: s.store.Get(m.game, o.name).Rating}})
	}
	m.players = [2]*client{}
	log.Printf("match %s ready, host %s at %s", m.id, h.name, hostIP)
}

func (s *Server) result(c *client, msg Msg) {
	m := s.matches[msg.Match]
	if m == nil || !m.ready || m.index(c.name) < 0 {
		s.send(c, Msg{Type: "error", Message: "no such match"})
		return
	}
	if m.done {
		s.send(c, Msg{Type: "error", Message: "result already recorded"})
		return
	}
	if msg.Outcome != "win" && msg.Outcome != "loss" {
		s.send(c, Msg{Type: "error", Message: "outcome must be win or loss"})
		return
	}
	i := m.index(c.name)
	m.reports[i] = msg.Outcome
	o := m.reports[1-i]
	if o == "" {
		s.send(c, Msg{Type: "result_pending", Match: m.id})
		return
	}
	m.done = true
	if o == msg.Outcome {
		for _, n := range m.names {
			s.sendTo(n, Msg{Type: "disputed", Match: m.id, Message: "both players reported the same result, no rating change"})
		}
		log.Printf("match %s disputed", m.id)
		return
	}
	w := 0
	if m.reports[1] == "win" {
		w = 1
	}
	s.rate(m, w, false)
}

// rate classe la partie : le joueur w (0 ou 1) l'a gagnée.
func (s *Server) rate(m *match, w int, auto bool) {
	m.done = true
	wr, lr, delta, err := s.store.Apply(m.game, m.names[w], m.names[1-w])
	if err != nil {
		log.Printf("saving ratings: %v", err)
	}
	s.sendTo(m.names[w], Msg{Type: "rated", Match: m.id, Game: m.game, Rating: wr.Rating, Delta: delta, Auto: auto, Ratings: s.store.All(m.names[w])})
	s.sendTo(m.names[1-w], Msg{Type: "rated", Match: m.id, Game: m.game, Rating: lr.Rating, Delta: -delta, Auto: auto, Ratings: s.store.All(m.names[1-w])})
	how := "déclaré"
	if auto {
		how = "automatique"
	}
	log.Printf("match %s: %s beat %s (±%d, résultat %s)", m.id, m.names[w], m.names[1-w], delta, how)
}

// AutoGrace : délai pendant lequel le second joueur peut contredire le
// résultat automatique envoyé par le premier.
var AutoGrace = 30 * time.Second

// autoResult enregistre ce que le jeu d'un des joueurs (pair reporter) a vu :
// le joueur name est passé à l'état status (1 = victoire, 2 = défaite). Les
// deux jeux calculent la même partie (lockstep) : s'ils sont d'accord, la
// partie est classée ; si l'un ne dit rien pendant AutoGrace, on garde
// l'autre ; s'ils se contredisent, elle est contestée.
func (s *Server) autoResult(m *match, reporter int, name string, status int) {
	if m.done || !m.ready {
		return
	}
	i := m.index(name)
	if i < 0 || (status != 1 && status != 2) {
		return
	}
	w := i
	if status == 2 {
		w = 1 - i
	}
	r := 0
	if peerOf(1, m.host) == reporter {
		r = 1
	}
	if m.auto[r] != 0 {
		return // seul le premier changement d'état vu par chaque jeu compte
	}
	m.auto[r] = w + 1
	log.Printf("match %s: le jeu de %s voit %s %s", m.id, m.names[r], name, map[int]string{1: "gagner", 2: "perdre"}[status])
	if m.autoAt.IsZero() {
		m.autoAt = s.now()
	}
	if m.auto[1-r] == 0 {
		return
	}
	if m.auto[0] == m.auto[1] {
		s.rate(m, w, true)
		return
	}
	m.done = true
	for _, n := range m.names {
		s.sendTo(n, Msg{Type: "disputed", Match: m.id, Message: "the two games did not see the same result, no rating change"})
	}
	log.Printf("match %s disputed (résultats automatiques contradictoires)", m.id)
}

func newID() string {
	b := make([]byte, 6)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// peerOf : numéro de pair du joueur i dans le relais (1 = hôte, 2 = l'autre).
func peerOf(i, host int) int {
	if i == host {
		return 1
	}
	return 2
}

// newGUID rend un GUID aléatoire au format Windows ({XXXXXXXX-XXXX-…}) :
// l'identifiant de la partie DirectPlay que l'hôte crée et que l'autre rejoint.
func newGUID() string {
	b := make([]byte, 16)
	rand.Read(b)
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	return strings.ToUpper(fmt.Sprintf("{%x-%x-%x-%x-%x}", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16]))
}

func abs(x int) int {
	if x < 0 {
		return -x
	}
	return x
}
