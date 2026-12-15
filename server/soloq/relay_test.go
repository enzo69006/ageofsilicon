package soloq

import (
	"bufio"
	"encoding/binary"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

func relayDial(t *testing.T, addr, session string, peer int) (net.Conn, *bufio.Reader) {
	t.Helper()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	c.Write([]byte("AOSR1 " + session + " " + string(rune('0'+peer)) + "\n"))
	r := bufio.NewReader(c)
	c.SetReadDeadline(time.Now().Add(2 * time.Second))
	line, err := r.ReadString('\n')
	if err != nil || line != "OK\n" {
		t.Fatalf("hello pair %d : %q %v", peer, line, err)
	}
	return c, r
}

func relaySend(t *testing.T, c net.Conn, to byte, data string) {
	t.Helper()
	b := make([]byte, 5+len(data))
	binary.LittleEndian.PutUint32(b, uint32(len(data)))
	b[4] = to
	copy(b[5:], data)
	if _, err := c.Write(b); err != nil {
		t.Fatal(err)
	}
}

func relayRecv(t *testing.T, c net.Conn, r *bufio.Reader) (byte, string) {
	t.Helper()
	c.SetReadDeadline(time.Now().Add(2 * time.Second))
	h := make([]byte, 5)
	if _, err := io.ReadFull(r, h); err != nil {
		t.Fatal(err)
	}
	b := make([]byte, binary.LittleEndian.Uint32(h))
	if _, err := io.ReadFull(r, b); err != nil {
		t.Fatal(err)
	}
	return h[4], string(b)
}

func TestRelay(t *testing.T) {
	s, _, addr := setup(t)
	rl, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { rl.Close() })
	go s.ServeRelay(rl)
	s.RelayPort = rl.Addr().(*net.TCPAddr).Port

	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1-ror"})
		x.expect("queued")
	}
	s.Tick()
	id := a.expect("match_found").Match
	b.expect("match_found")
	a.send(Msg{Type: "accept", Match: id})
	b.send(Msg{Type: "accept", Match: id})
	ra, rb := a.expect("match_ready"), b.expect("match_ready")
	if ra.Relay != s.RelayPort || ra.Peer+rb.Peer != 3 {
		t.Fatalf("relais : %+v %+v", ra, rb)
	}
	host, join := ra, rb
	if rb.Peer == 1 {
		host, join = rb, ra
	}

	// le relais répond aussi sur le port de la file
	mc, mr := relayDial(t, addr, host.Session, 1)
	mc.Close()
	_ = mr

	// inconnu : refusé
	c, _ := net.Dial("tcp", rl.Addr().String())
	c.Write([]byte("AOSR1 {00000000-0000-0000-0000-000000000000} 1\n"))
	line, _ := bufio.NewReader(c).ReadString('\n')
	c.Close()
	if !strings.HasPrefix(line, "ERR") {
		t.Fatalf("partie inconnue acceptée : %q", line)
	}

	// le joueur qui rejoint parle avant que l'hôte soit là : gardé puis livré
	jc, jr := relayDial(t, rl.Addr().String(), join.Session, 2)
	relaySend(t, jc, 0, "enum")
	hc, hr := relayDial(t, rl.Addr().String(), host.Session, 1)
	if from, d := relayRecv(t, hc, hr); from != 2 || d != "enum" {
		t.Fatalf("hôte a reçu %d %q", from, d)
	}
	relaySend(t, hc, 2, "reply")
	if from, d := relayRecv(t, jc, jr); from != 1 || d != "reply" {
		t.Fatalf("l'autre a reçu %d %q", from, d)
	}
	relaySend(t, hc, 254, "ping-echo") // renvoyé à l'expéditeur, pas compté
	if from, d := relayRecv(t, hc, hr); from != 254 || d != "ping-echo" {
		t.Fatalf("écho : %d %q", from, d)
	}
	time.Sleep(20 * time.Millisecond)
	st, ok := s.RelayStatsOf(id)
	if !ok || st.BytesIn[0] != 5 || st.BytesIn[1] != 4 {
		t.Fatalf("stats : %+v", st)
	}
}

// readyMatch met Alice et Bob dans une partie prête et rend leurs messages
// match_ready et l'adresse du relais.
func readyMatch(t *testing.T) (*Server, *clock, *tc, *tc, Msg, Msg, string) {
	t.Helper()
	s, ck, addr := setup(t)
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1-ror"})
		x.expect("queued")
	}
	s.Tick()
	id := a.expect("match_found").Match
	b.expect("match_found")
	a.send(Msg{Type: "accept", Match: id})
	b.send(Msg{Type: "accept", Match: id})
	return s, ck, a, b, a.expect("match_ready"), b.expect("match_ready"), addr
}

func report(t *testing.T, addr string, ready Msg, line string) {
	t.Helper()
	c, _ := relayDial(t, addr, ready.Session, ready.Peer)
	relaySend(t, c, 253, "AOSRxxxx"+line)
}

func TestAutoResultAgreed(t *testing.T) {
	_, _, a, b, ra, rb, addr := readyMatch(t)
	report(t, addr, ra, "R Bob 2")   // le jeu d'Alice voit Bob perdre
	report(t, addr, rb, "R Alice 1") // celui de Bob voit Alice gagner
	wa, wb := a.expect("rated"), b.expect("rated")
	if !wa.Auto || wa.Delta != 16 || wb.Delta != -16 {
		t.Fatalf("%+v %+v", wa, wb)
	}
}

func TestAutoResultSingleAfterGrace(t *testing.T) {
	s, ck, a, b, ra, _, addr := readyMatch(t)
	report(t, addr, ra, "R Alice 2") // Alice abandonne, Bob ne dit rien
	time.Sleep(50 * time.Millisecond)
	s.Tick()
	ck.add(AutoGrace + time.Second)
	s.Tick()
	if m := b.expect("rated"); m.Delta != 16 || !m.Auto {
		t.Fatalf("%+v", m)
	}
	a.expect("rated")
}

func TestAutoResultContradiction(t *testing.T) {
	_, _, a, b, ra, rb, addr := readyMatch(t)
	report(t, addr, ra, "R Alice 1")
	report(t, addr, rb, "R Bob 1")
	a.expect("disputed")
	b.expect("disputed")
}
