package soloq

import (
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

// InitialRating est le classement d'un joueur qui n'a jamais joué ce jeu.
const InitialRating = 1000

// kFactor est le coefficient Elo.
const kFactor = 32

// Record est le classement d'un joueur sur un jeu.
type Record struct {
	Rating int `json:"rating"`
	Wins   int `json:"wins"`
	Losses int `json:"losses"`
}

// Store garde les classements (jeu → pseudo en minuscules → Record) et les
// écrit dans un fichier JSON à chaque changement. Sans chemin, tout reste en
// mémoire (tests).
type Store struct {
	mu   sync.Mutex
	path string
	data map[string]map[string]Record
}

// OpenStore lit le fichier s'il existe.
func OpenStore(path string) (*Store, error) {
	s := &Store{path: path, data: map[string]map[string]Record{}}
	if path == "" {
		return s, nil
	}
	b, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return s, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(b, &s.data); err != nil {
		return nil, err
	}
	return s, nil
}

func key(name string) string { return strings.ToLower(name) }

// Get rend le classement du joueur sur ce jeu (InitialRating s'il n'existe pas).
func (s *Store) Get(game, name string) Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.get(game, name)
}

func (s *Store) get(game, name string) Record {
	if r, ok := s.data[game][key(name)]; ok {
		return r
	}
	return Record{Rating: InitialRating}
}

// All rend tous les classements du joueur, par jeu.
func (s *Store) All(name string) map[string]Record {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string]Record{}
	for game, players := range s.data {
		if r, ok := players[key(name)]; ok {
			out[game] = r
		}
	}
	return out
}

// Expected est la probabilité Elo que a batte b.
func Expected(a, b int) float64 {
	return 1 / (1 + math.Pow(10, float64(b-a)/400))
}

// Apply enregistre la victoire de winner sur loser et rend les nouveaux
// classements et la variation (positive pour le gagnant).
func (s *Store) Apply(game, winner, loser string) (w, l Record, delta int, err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	w, l = s.get(game, winner), s.get(game, loser)
	delta = int(math.Round(kFactor * (1 - Expected(w.Rating, l.Rating))))
	if delta < 1 {
		delta = 1
	}
	w.Rating += delta
	w.Wins++
	l.Rating -= delta
	l.Losses++
	if s.data[game] == nil {
		s.data[game] = map[string]Record{}
	}
	s.data[game][key(winner)] = w
	s.data[game][key(loser)] = l
	return w, l, delta, s.save()
}

func (s *Store) save() error {
	if s.path == "" {
		return nil
	}
	b, err := json.MarshalIndent(s.data, "", "  ")
	if err != nil {
		return err
	}
	tmp := filepath.Join(filepath.Dir(s.path), "."+filepath.Base(s.path)+".tmp")
	if err := os.WriteFile(tmp, b, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}
