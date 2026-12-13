package soloq

import (
	"bufio"
	"encoding/json"
	"net"
	"regexp"
	"sync"
	"testing"
	"time"
)

var guidRe = regexp.MustCompile(`^\{[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\}$`)

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time      { c.mu.Lock(); defer c.mu.Unlock(); return c.t }
func (c *clock) add(d time.Duration) { c.mu.Lock(); c.t = c.t.Add(d); c.mu.Unlock() }

type tc struct {
	t   *testing.T
	enc *json.Encoder
	sc  *bufio.Scanner
	c   net.Conn
}

func setup(t *testing.T) (*Server, *clock, string) {
	t.Helper()
	store, _ := OpenStore("")
	s := New(store)
	ck := &clock{t: time.Unix(1_000_000, 0)}
	s.now = ck.now
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			conn, err := l.Accept()
			if err != nil {
				return
			}
			go s.handle(conn)
		}
	}()
	return s, ck, l.Addr().String()
}

func dial(t *testing.T, addr, name, lan string) *tc {
	t.Helper()
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	x := &tc{t: t, enc: json.NewEncoder(c), sc: bufio.NewScanner(c), c: c}
	x.send(Msg{Type: "hello", V: ProtocolVersion, Name: name, LanIP: lan})
	x.expect("welcome")
	return x
}

func (x *tc) send(m Msg) {
	if err := x.enc.Encode(m); err != nil {
		x.t.Fatal(err)
	}
}

// expect lit jusqu'au prochain message du type voulu (en sautant "status").
func (x *tc) expect(typ string) Msg {
	x.t.Helper()
	x.c.SetReadDeadline(time.Now().Add(2 * time.Second))
	for x.sc.Scan() {
		var m Msg
		if err := json.Unmarshal(x.sc.Bytes(), &m); err != nil {
			x.t.Fatal(err)
		}
		if m.Type == "status" && typ != "status" {
			continue
		}
		if m.Type != typ {
			x.t.Fatalf("attendu %s, reçu %s", typ, x.sc.Text())
		}
		return m
	}
	x.t.Fatalf("attendu %s : %v", typ, x.sc.Err())
	return Msg{}
}

func TestFullMatch(t *testing.T) {
	s, _, addr := setup(t)
	a := dial(t, addr, "Alice", "192.168.1.10")
	b := dial(t, addr, "Bob", "192.168.1.20")
	a.send(Msg{Type: "queue", Game: "aoe1-ror"})
	a.expect("queued")
	b.send(Msg{Type: "queue", Game: "aoe1-ror", HostOK: true})
	b.expect("queued")
	s.Tick()
	fa, fb := a.expect("match_found"), b.expect("match_found")
	if fa.Match != fb.Match || fa.Opponent.Name != "Bob" || fa.Opponent.Rating != InitialRating {
		t.Fatalf("partie : %+v %+v", fa, fb)
	}
	a.send(Msg{Type: "accept", Match: fa.Match})
	b.send(Msg{Type: "accept", Match: fa.Match})
	ra, rb := a.expect("match_ready"), b.expect("match_ready")
	// Bob accepte d'héberger ; même IP publique (127.0.0.1) → adresse locale de Bob
	if rb.Role != "host" || ra.Role != "join" || ra.HostIP != "192.168.1.20" ||
		ra.Session == "" || ra.Session != rb.Session || !guidRe.MatchString(ra.Session) {
		t.Fatalf("rôles : %+v %+v", ra, rb)
	}
	a.send(Msg{Type: "result", Match: fa.Match, Outcome: "win"})
	a.expect("result_pending")
	b.send(Msg{Type: "result", Match: fa.Match, Outcome: "loss"})
	wa, wb := a.expect("rated"), b.expect("rated")
	if wa.Delta != 16 || wa.Rating != 1016 || wb.Delta != -16 || wb.Rating != 984 {
		t.Fatalf("classement : %+v %+v", wa, wb)
	}
	if r := s.store.Get("aoe1-ror", "alice"); r.Wins != 1 || r.Rating != 1016 {
		t.Fatalf("stockage : %+v", r)
	}
	a.send(Msg{Type: "result", Match: fa.Match, Outcome: "win"})
	a.expect("error")
}

func TestDisputed(t *testing.T) {
	s, _, addr := setup(t)
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1"})
		x.expect("queued")
	}
	s.Tick()
	id := a.expect("match_found").Match
	b.expect("match_found")
	a.send(Msg{Type: "accept", Match: id})
	b.send(Msg{Type: "accept", Match: id})
	a.expect("match_ready")
	b.expect("match_ready")
	a.send(Msg{Type: "result", Match: id, Outcome: "win"})
	a.expect("result_pending")
	b.send(Msg{Type: "result", Match: id, Outcome: "win"})
	a.expect("disputed")
	b.expect("disputed")
	if r := s.store.Get("aoe1", "Alice"); r.Rating != InitialRating {
		t.Fatalf("classement changé : %+v", r)
	}
}

func TestDeclineRequeuesOpponent(t *testing.T) {
	s, _, addr := setup(t)
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1"})
		x.expect("queued")
	}
	s.Tick()
	id := a.expect("match_found").Match
	b.expect("match_found")
	b.send(Msg{Type: "decline", Match: id})
	if m := a.expect("match_cancelled"); m.Reason != "opponent_declined" {
		t.Fatalf("raison : %+v", m)
	}
	a.expect("queued")
	if m := b.expect("match_cancelled"); m.Reason != "declined" {
		t.Fatalf("raison : %+v", m)
	}
	s.mu.Lock()
	inQueue := s.queueSize("aoe1")
	s.mu.Unlock()
	if inQueue != 1 {
		t.Fatalf("file : %d", inQueue)
	}
}

func TestAcceptTimeout(t *testing.T) {
	s, ck, addr := setup(t)
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1"})
		x.expect("queued")
	}
	s.Tick()
	id := a.expect("match_found").Match
	b.expect("match_found")
	a.send(Msg{Type: "accept", Match: id})
	time.Sleep(50 * time.Millisecond)
	ck.add(AcceptTimeout + time.Second)
	s.Tick()
	if m := a.expect("match_cancelled"); m.Reason != "opponent_timeout" {
		t.Fatalf("raison : %+v", m)
	}
	a.expect("queued")
	b.expect("match_cancelled")
}

func TestRatingWindow(t *testing.T) {
	s, ck, addr := setup(t)
	s.store.data["aoe1"] = map[string]Record{"alice": {Rating: 1400}}
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1"})
		x.expect("queued")
	}
	s.Tick() // écart 400 > 100 : pas d'appariement
	ck.add(61 * time.Second)
	s.Tick() // fenêtre 405 : appariés
	if m := a.expect("match_found"); m.Opponent.Name != "Bob" {
		t.Fatalf("%+v", m)
	}
}

func TestNameTaken(t *testing.T) {
	_, _, addr := setup(t)
	dial(t, addr, "Alice", "")
	c, _ := net.Dial("tcp", addr)
	defer c.Close()
	json.NewEncoder(c).Encode(Msg{Type: "hello", V: ProtocolVersion, Name: "alice"})
	x := &tc{t: t, sc: bufio.NewScanner(c), c: c}
	if m := x.expect("error"); m.Reason != "name_taken" {
		t.Fatalf("%+v", m)
	}
}

func TestDisconnectWhilePending(t *testing.T) {
	s, _, addr := setup(t)
	a, b := dial(t, addr, "Alice", ""), dial(t, addr, "Bob", "")
	for _, x := range []*tc{a, b} {
		x.send(Msg{Type: "queue", Game: "aoe1"})
		x.expect("queued")
	}
	s.Tick()
	a.expect("match_found")
	b.expect("match_found")
	b.c.Close()
	if m := a.expect("match_cancelled"); m.Reason != "opponent_disconnected" {
		t.Fatalf("%+v", m)
	}
	a.expect("queued")
}
