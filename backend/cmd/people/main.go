// Command people adds made-up people to the `dev` environment, for trying the
// app by hand. Run it with `make people` while `make run` is running. Running
// it again changes nothing.
//
// With -to <username>, some of them also send that person an interest, everyone
// who was asked by that person says yes, and matches write or answer.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"math/rand/v2"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Fixed, so that this never touches another environment.
const (
	api      = "http://localhost:8080/v1/"
	database = "postgres://lensdm:lensdm@localhost:5432/lensdm?sslmode=disable"
	prefix   = "demo."
)

type made struct {
	first, last, gender, born, city, job, education, community, tongue, bio string
	height                                                                  int
	verified                                                                bool
	birthTime                                                               string // empty: no birth details
	captions                                                                [2]string
}

var everyone = []made{
	{"Nimal", "Fernando", "male", "1995-03-12", "Negombo", "Civil engineer", "BSc Engineering, Moratuwa", "Sinhala Christian", "Sinhala", "Weekends are for the beach and my mother's fish curry.", 176, true, "06:40", [2]string{"Evening walk in Negombo", "Quiet morning before work"}},
	{"Kavitha", "Rajan", "female", "1997-08-25", "Jaffna", "Teacher", "BEd, University of Jaffna", "Tamil Hindu", "Tamil", "I teach maths and grow too many plants.", 160, true, "14:05", [2]string{"Home for the holidays", "Rain is coming"}},
	{"Arjun", "Sivakumar", "male", "1993-11-02", "Colombo", "Software developer", "BSc Computer Science", "Tamil Hindu", "Tamil", "Looking for someone who laughs easily. Family matters a lot to me.", 181, true, "21:15", [2]string{"Galle Face, no filter needed", "Early train to Kandy"}},
	{"Sanduni", "Perera", "female", "1998-01-19", "Kandy", "Doctor", "MBBS, Peradeniya", "Sinhala Buddhist", "Sinhala", "Night shifts, strong tea and old Sinhala songs.", 163, true, "04:30", [2]string{"Hills behind our house", "A day off at last"}},
	{"Ruwan", "Wickramasinghe", "male", "1991-06-30", "Galle", "Hotel manager", "Diploma in Hospitality", "Sinhala Buddhist", "Sinhala", "I cook better than I dance.", 172, true, "09:50", [2]string{"The fort at sunset", "Slow Sunday"}},
	{"Tharani", "Selvam", "female", "1995-12-08", "Batticaloa", "Accountant", "CIMA", "Tamil Hindu", "Tamil", "Close to my two sisters. I like long drives and short meetings.", 158, true, "17:20", [2]string{"The lagoon this evening", "Found a new road today"}},
	{"Dilshan", "Jayasuriya", "male", "1996-09-14", "Kurunegala", "Bank officer", "BCom", "Sinhala Buddhist", "Sinhala", "Cricket, books and a very spoiled dog.", 169, true, "", [2]string{"Match day", "After the storm"}},
	{"Ishara", "de Silva", "female", "1994-04-03", "Colombo", "Architect", "MSc Architecture", "Sinhala Buddhist", "Sinhala", "I draw buildings and get lost in cities.", 167, true, "11:11", [2]string{"Colours of the south", "Sketching weather"}},
	{"Pradeep", "Nair", "male", "1999-02-21", "Trincomalee", "Diving teacher", "", "Tamil Christian", "Tamil", "More time under water than above it.", 178, false, "", [2]string{"Office view", "Back from the reef"}},
	{"Fathima", "Rizwan", "female", "1999-10-17", "Kattankudy", "Pharmacist", "BPharm", "Muslim", "Tamil", "", 155, false, "", [2]string{"First post here", "Hello from the east coast"}},
}

func (m made) login() string  { return prefix + strings.ToLower(m.first) }
func (m made) handle() string { return m.login() + ".lens" }

type client struct{ token string }

type apiError struct {
	path, code string
	status     int
}

func (e apiError) Error() string { return fmt.Sprintf("%s: %d %s", e.path, e.status, e.code) }

// call sends one request. out may be nil.
func (c client) call(method, path string, in, out any) error {
	var body io.Reader
	if in != nil {
		raw, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(method, api+path, body)
	if err != nil {
		return err
	}
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode >= 300 {
		var e struct{ Error struct{ Code string } }
		_ = json.NewDecoder(res.Body).Decode(&e)
		return apiError{path, e.Error.Code, res.StatusCode}
	}
	if out == nil {
		return nil
	}
	return json.NewDecoder(res.Body).Decode(out)
}

func (c client) upload(purpose string, jpeg []byte) (string, error) {
	var link struct {
		ID, URL string
		Headers map[string]string
	}
	if err := c.call("POST", "uploads", map[string]any{"purpose": purpose, "content_type": "image/jpeg", "size_bytes": len(jpeg)}, &link); err != nil {
		return "", err
	}
	req, err := http.NewRequest("PUT", link.URL, bytes.NewReader(jpeg))
	if err != nil {
		return "", err
	}
	for k, v := range link.Headers {
		if !strings.EqualFold(k, "Content-Length") {
			req.Header.Set(k, v)
		}
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return "", fmt.Errorf("upload: %s", res.Status)
	}
	return link.ID, nil
}

func signIn(name string) (client, error) {
	var out struct{ Token string }
	err := client{}.call("POST", "auth/dev", map[string]string{"name": name}, &out)
	return client{out.Token}, err
}

func main() {
	to := flag.String("to", "", "username of the person to send interests to")
	flag.Parse()
	log.SetFlags(0)
	if err := run(context.Background(), strings.TrimPrefix(strings.ToLower(*to), "@")); err != nil {
		log.Fatal(err)
	}
}

func run(ctx context.Context, to string) error {
	if _, err := signIn(everyone[0].login()); err != nil {
		return fmt.Errorf("the server does not answer; start it with `make run` in another window (%w)", err)
	}
	pool, err := pgxpool.New(ctx, database)
	if err != nil {
		return err
	}
	defer pool.Close()

	clients := make([]client, len(everyone))
	fresh := make([]bool, len(everyone))
	for i, m := range everyone {
		if clients[i], err = signIn(m.login()); err != nil {
			return err
		}
		if fresh[i], err = add(ctx, pool, clients[i], m, i); err != nil {
			return fmt.Errorf("%s: %w", m.first, err)
		}
	}
	// In rounds, so that the feed is mixed.
	for round := range 2 {
		for i, m := range everyone {
			if !fresh[i] {
				continue
			}
			id, err := clients[i].upload("post_photo", scene(i*2+round))
			if err != nil {
				return err
			}
			if err := clients[i].call("POST", "posts", map[string]any{"caption": m.captions[round],
				"photos": []map[string]any{{"upload_id": id, "width": width, "height": height}}}, nil); err != nil {
				return err
			}
		}
	}
	log.Printf("%d made-up people are in the app; their usernames start with %s", len(everyone), prefix)
	if to == "" {
		log.Print("To get interests from them, sign up in the app, then run: make people TO=<your username>")
		return nil
	}
	return meet(ctx, pool, clients, to)
}

var answers = []string{
	"That sounds lovely. Tell me more!",
	"I was just thinking about you. How was your day?",
	"My family would like to hear more about yours.",
	"Ha, same here! What do you do on weekends?",
}

// write says hello in a new conversation, or answers if it is m's turn.
func write(c client, m made, to string) error {
	var list struct {
		Conversations []struct {
			ID          string
			Person      struct{ ID string }
			LastMessage *struct {
				Sender string `json:"sender_id"`
				ID     string
			} `json:"last_message"`
		}
	}
	if err := c.call("GET", "conversations", nil, &list); err != nil {
		return err
	}
	for _, chat := range list.Conversations {
		if chat.Person.ID != to || (chat.LastMessage != nil && chat.LastMessage.Sender != to) {
			continue
		}
		text := "Hello! I'm " + m.first + ". Nice to meet you."
		if chat.LastMessage != nil {
			text = answers[rand.IntN(len(answers))]
			if err := c.call("PUT", "conversations/"+chat.ID+"/read", map[string]string{"message_id": chat.LastMessage.ID}, nil); err != nil {
				return err
			}
		}
		if err := c.call("POST", "conversations/"+chat.ID+"/messages", map[string]string{"client_id": uuid(), "body": text}, nil); err != nil {
			return err
		}
		log.Printf("%s wrote to you", m.first)
	}
	return nil
}

func uuid() string {
	return fmt.Sprintf("%08x-%04x-4%03x-8%03x-%012x", rand.Uint32(), rand.IntN(1<<16), rand.IntN(1<<12), rand.IntN(1<<12), rand.Int64N(1<<48))
}

// add creates one person, unless they are there already.
func add(ctx context.Context, pool *pgxpool.Pool, c client, m made, n int) (bool, error) {
	if err := c.call("GET", "me/profile", nil, nil); err == nil {
		return false, nil
	}
	if err := c.call("PUT", "me/profile", map[string]any{
		"handle": m.handle(), "first_name": m.first, "last_name": m.last, "gender": m.gender, "date_of_birth": m.born, "height_cm": m.height,
		"community": m.community, "mother_tongue": m.tongue, "education": m.education, "job": m.job, "city": m.city, "bio": m.bio,
	}, nil); err != nil {
		return false, err
	}
	if m.birthTime != "" {
		if err := c.call("PUT", "me/horoscope", map[string]any{"name_at_birth": m.first + " " + m.last, "birth_time": m.birthTime,
			"birth_place": "Colombo", "timezone": "Asia/Colombo", "latitude": 6.9271, "longitude": 79.8612, "visible_to": "matches"}, nil); err != nil {
			return false, err
		}
	}
	id, err := c.upload("profile_photo", portrait(n, m.gender == "female"))
	if err != nil {
		return false, err
	}
	if err := c.call("POST", "me/photos", map[string]string{"upload_id": id}, nil); err != nil {
		return false, err
	}
	// The two decisions an administrator makes for real people.
	if _, err := pool.Exec(ctx, `UPDATE profile_photos SET status = 'approved' WHERE profile_id = (SELECT id FROM profiles WHERE handle = $1)`, m.handle()); err != nil {
		return false, err
	}
	if m.verified {
		born, err := time.Parse(time.DateOnly, m.born)
		if err != nil {
			return false, err
		}
		if _, err := pool.Exec(ctx, `UPDATE people SET legal_name = $2, date_of_birth = $3, verified_at = NOW()
WHERE id = (SELECT person_id FROM profiles WHERE handle = $1)`, m.handle(), m.first+" "+m.last, born); err != nil {
			return false, err
		}
	}
	return true, nil
}

// meet sends interests to one person and accepts that person's own.
func meet(ctx context.Context, pool *pgxpool.Pool, clients []client, to string) error {
	var id, gender string
	if err := pool.QueryRow(ctx, `SELECT p.id::text, d.gender FROM profiles p JOIN profile_details d ON d.profile_id = p.id WHERE p.handle IN ($1, $1 || '.lens') ORDER BY p.handle = $1 DESC LIMIT 1`, to).Scan(&id, &gender); err != nil {
		return fmt.Errorf("nobody has the username %q; sign up in the app first (%w)", to, err)
	}
	sent := 0
	for i, m := range everyone {
		if !m.verified || m.gender == gender {
			continue
		}
		var list struct {
			Interests []struct {
				ID, Status string
				Person     struct{ ID string }
			}
		}
		if err := clients[i].call("GET", "interests?direction=received", nil, &list); err != nil {
			return err
		}
		asked := false
		for _, in := range list.Interests {
			if in.Person.ID == id && in.Status == "pending" {
				asked = true
				if err := clients[i].call("POST", "interests/"+in.ID+"/accept", nil, nil); err != nil {
					log.Printf("%s could not say yes: %v", m.first, err)
				} else {
					log.Printf("%s said yes to you", m.first)
				}
			}
		}
		if err := write(clients[i], m, id); err != nil {
			return err
		}
		if asked || sent == 2 {
			continue
		}
		// Refused if they already asked, matched or were declined.
		if err := clients[i].call("POST", "interests", map[string]string{"profile_id": id}, nil); err == nil {
			sent++
			log.Printf("%s sent you an interest", m.first)
		}
	}
	if sent == 0 {
		log.Print("Nobody new sent you an interest")
	}
	return nil
}
