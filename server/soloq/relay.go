package soloq

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Relais du trafic du jeu. Il écoute sur le port de la file (connexions qui
// commencent par « AOSR1 ») et, si on le demande, sur un port à lui. Chaque joueur d'une partie prête ouvre une
// connexion TCP sortante (fournisseur DirectPlay aosrelay.dll), s'annonce
// avec « AOSR1 <session> <pair>\n », reçoit « OK\n », puis échange des trames
// [longueur u32 LE][pair u8][données]. À l'envoi, le pair est la destination
// (0 = tous les autres) ; à la réception, c'est l'origine. Rien à ouvrir chez
// les joueurs : seul le serveur écoute.

const maxFrame = 1 << 20

// peerServer : trame pour le serveur lui-même. Après l'en-tête du fournisseur
// (8 octets), une ligne « R <pseudo> <état> » : le jeu a vu ce joueur passer à
// l'état 1 (victoire) ou 2 (défaite).
const peerServer = 253

// peerEcho : trame renvoyée à son expéditeur (mesure de latence du fournisseur).
const peerEcho = 254

// maxPending borne ce qu'on garde pour un pair pas encore connecté (le jeu de
// l'un démarre avant celui de l'autre).
const maxPending = 1 << 20

type relayPeer struct {
	conn      net.Conn
	ready     bool       // trames en attente déjà envoyées : on écrit directement
	mu        sync.Mutex // écritures
	pending   [][]byte   // trames reçues avant sa connexion
	pendBytes int
	connected time.Time
	left      time.Time
	bytesIn   int64
}

type relayMatch struct {
	peers [2]relayPeer
}

// RelayStats résume le trafic relayé d'une partie, par pair (1 puis 2).
type RelayStats struct {
	Connected [2]time.Time
	Left      [2]time.Time
	BytesIn   [2]int64
}

// ServeRelay accepte les connexions du relais jusqu'à la fermeture de l.
func (s *Server) ServeRelay(l net.Listener) error {
	for {
		conn, err := l.Accept()
		if err != nil {
			return err
		}
		go s.handleRelay(conn, bufio.NewReaderSize(conn, 64<<10))
	}
}

func (s *Server) handleRelay(conn net.Conn, r *bufio.Reader) {
	defer conn.Close()
	conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	line, err := r.ReadString('\n')
	if err != nil {
		return
	}
	f := strings.Fields(line)
	if len(f) != 3 || f[0] != "AOSR1" {
		fmt.Fprint(conn, "ERR bad hello\n")
		return
	}
	peer, err := strconv.Atoi(f[2])
	if err != nil || peer < 1 || peer > 2 {
		fmt.Fprint(conn, "ERR bad peer\n")
		return
	}
	rm, ok := s.attachRelay(f[1], peer, conn)
	if !ok {
		fmt.Fprint(conn, "ERR unknown match\n")
		return
	}
	conn.SetReadDeadline(time.Time{})
	if tc, ok := conn.(*net.TCPConn); ok {
		tc.SetNoDelay(true)
	}
	me := &rm.peers[peer-1]
	me.mu.Lock()
	fmt.Fprint(conn, "OK\n")
	me.mu.Unlock()
	s.flushPending(rm, peer)
	log.Printf("relais %s : pair %d connecté (%s)", f[1], peer, conn.RemoteAddr())

	hdr := make([]byte, 5)
	for {
		if _, err := io.ReadFull(r, hdr); err != nil {
			break
		}
		n := binary.LittleEndian.Uint32(hdr[:4])
		if n == 0 || n > maxFrame {
			break
		}
		frame := make([]byte, 5+n)
		binary.LittleEndian.PutUint32(frame[:4], n)
		frame[4] = byte(peer) // origine
		if _, err := io.ReadFull(r, frame[5:]); err != nil {
			break
		}
		to := int(hdr[4])
		if to != peerEcho {
			s.mu.Lock()
			me.bytesIn += int64(n)
			s.mu.Unlock()
		}
		if to == peerEcho { // mesure du temps d'aller-retour : renvoyée telle quelle
			frame[4] = peerEcho
			s.deliverConn(me, conn, frame)
			continue
		}
		if to == peerServer {
			s.relayReport(f[1], peer, frame[5:])
			continue
		}
		for q := 1; q <= 2; q++ {
			if q != peer && (to == 0 || to == q) {
				s.deliver(rm, q, frame)
			}
		}
	}
	s.mu.Lock()
	if me.conn == conn {
		me.conn = nil
		me.left = s.now()
	}
	sent, since := me.bytesIn, me.connected
	s.mu.Unlock()
	log.Printf("relais %s : pair %d parti après %s, %d octets envoyés", f[1], peer,
		time.Since(since).Round(time.Second), sent)
}

func (s *Server) relayReport(session string, peer int, data []byte) {
	if len(data) < 8 {
		return
	}
	f := strings.Fields(string(data[8:]))
	if len(f) != 3 || f[0] != "R" {
		return
	}
	status, err := strconv.Atoi(f[2])
	if err != nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, m := range s.matches {
		if m.ready && strings.EqualFold(m.session, session) {
			s.autoResult(m, peer, f[1], status)
			return
		}
	}
}

// attachRelay inscrit la connexion du pair dans la partie prête de ce GUID.
func (s *Server) attachRelay(session string, peer int, conn net.Conn) (*relayMatch, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, m := range s.matches {
		if m.ready && strings.EqualFold(m.session, session) {
			if m.relay == nil {
				m.relay = &relayMatch{}
			}
			p := &m.relay.peers[peer-1]
			if p.conn != nil {
				p.conn.Close() // reconnexion : la nouvelle remplace l'ancienne
			}
			p.conn, p.connected, p.ready = conn, s.now(), false
			return m.relay, true
		}
	}
	return nil, false
}

func (s *Server) deliver(rm *relayMatch, to int, frame []byte) {
	s.mu.Lock()
	p := &rm.peers[to-1]
	conn := p.conn
	if conn == nil || !p.ready {
		if p.pendBytes+len(frame) <= maxPending {
			p.pending = append(p.pending, frame)
			p.pendBytes += len(frame)
		}
		s.mu.Unlock()
		return
	}
	s.mu.Unlock()
	p.mu.Lock()
	conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
	_, err := conn.Write(frame)
	p.mu.Unlock()
	if err != nil {
		conn.Close()
	}
}

// flushPending envoie au pair ce qui l'attendait, dans l'ordre, puis le
// passe en écriture directe.
func (s *Server) deliverConn(p *relayPeer, conn net.Conn, frame []byte) {
	p.mu.Lock()
	defer p.mu.Unlock()
	conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
	if _, err := conn.Write(frame); err != nil {
		conn.Close()
	}
}

func (s *Server) flushPending(rm *relayMatch, peer int) {
	p := &rm.peers[peer-1]
	p.mu.Lock()
	defer p.mu.Unlock()
	for {
		s.mu.Lock()
		pending, conn := p.pending, p.conn
		p.pending, p.pendBytes = nil, 0
		if len(pending) == 0 {
			p.ready = conn != nil
			s.mu.Unlock()
			return
		}
		s.mu.Unlock()
		if conn == nil {
			return
		}
		for _, f := range pending {
			if _, err := conn.Write(f); err != nil {
				conn.Close()
				return
			}
		}
	}
}

// RelayStatsOf rend le trafic relayé de la partie (false si rien n'est passé).
func (s *Server) RelayStatsOf(matchID string) (RelayStats, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.matches[matchID]
	if m == nil || m.relay == nil {
		return RelayStats{}, false
	}
	var st RelayStats
	for i := range m.relay.peers {
		p := &m.relay.peers[i]
		st.Connected[i], st.Left[i], st.BytesIn[i] = p.connected, p.left, p.bytesIn
	}
	return st, true
}
