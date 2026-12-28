// Package profile holds what people say about themselves: their profile,
// photos, partner preferences, settings and birth details.
package profile

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/matching"
	"lensdm/internal/storage"
)

const (
	minAge    = 18
	maxAge    = 100
	maxPhotos = 6
)

var (
	errNoProfile   = errors.New("no profile yet")
	errNotFound    = errors.New("not found")
	errHandleTaken = errors.New("this handle is taken")
	errUnderage    = errors.New("lensDM is only for people aged 18 or over")
	errLocked      = errors.New("name, date of birth and gender cannot change after verification")
	errPhotoLimit  = fmt.Errorf("a profile can have at most %d photos", maxPhotos)
)

// invalidError is a mistake in the request. Its text is safe to show.
type invalidError string

func (e invalidError) Error() string { return string(e) }

func invalid(format string, args ...any) error { return invalidError(fmt.Sprintf(format, args...)) }

// Service implements the package.
type Service struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	engines *matching.Registry
	compat  *matching.Orchestrator
	logger  *slog.Logger
	now     func() time.Time
}

// New returns a Service.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, engines *matching.Registry, logger *slog.Logger) *Service {
	return &Service{pool: pool, uploads: uploads, engines: engines, compat: matching.NewOrchestrator(engines, logger), logger: logger, now: time.Now}
}

// Input is what a person fills in about themselves.
type Input struct {
	Handle       string `json:"handle"`
	FirstName    string `json:"first_name"`
	LastName     string `json:"last_name"`
	DateOfBirth  string `json:"date_of_birth"` // YYYY-MM-DD
	Gender       string `json:"gender"`
	HeightCM     *int   `json:"height_cm"`
	Community    string `json:"community"`
	MotherTongue string `json:"mother_tongue"`
	Education    string `json:"education"`
	Job          string `json:"job"`
	City         string `json:"city"`
	Bio          string `json:"bio"`
}

// Mine is a person's own profile, with everything in it.
type Mine struct {
	ID           string    `json:"id"`
	Status       string    `json:"status"`
	Verified     bool      `json:"verified"`
	Handle       string    `json:"handle"`
	FirstName    string    `json:"first_name"`
	LastName     string    `json:"last_name"`
	DateOfBirth  string    `json:"date_of_birth"`
	Gender       string    `json:"gender"`
	HeightCM     *int      `json:"height_cm"`
	Community    string    `json:"community"`
	MotherTongue string    `json:"mother_tongue"`
	Education    string    `json:"education"`
	Job          string    `json:"job"`
	City         string    `json:"city"`
	Bio          string    `json:"bio"`
	Photos       []Photo   `json:"photos"`
	Stats        Stats     `json:"stats"`
	CreatedAt    time.Time `json:"created_at"`
}

// Public is a profile as someone else sees it.
type Public struct {
	ID           string   `json:"id"`
	Handle       string   `json:"handle"`
	FirstName    string   `json:"first_name"`
	LastName     *string  `json:"last_name"` // null until the two people match
	Matched      bool     `json:"matched"`
	Verified     bool     `json:"verified"`
	Age          int      `json:"age"`
	Gender       string   `json:"gender"`
	HeightCM     *int     `json:"height_cm"`
	Community    string   `json:"community"`
	MotherTongue string   `json:"mother_tongue"`
	Education    string   `json:"education"`
	Job          string   `json:"job"`
	City         string   `json:"city"`
	Bio          string   `json:"bio"`
	PhotoURLs    []string `json:"photo_urls"`
	Followed     bool     `json:"followed"` // by the person asking
	Muted        bool     `json:"muted"`    // the person asking doesn't want their posts in the feed
	Fits         bool     `json:"fits"`     // the preferences of the person asking
	Stats        Stats    `json:"stats"`
}

// Stats are the numbers shown on a profile.
type Stats struct {
	Followers int `json:"followers"`
	Following int `json:"following"`
	// InterestsIn have sent them an interest, InterestsOut got one from them.
	// Both leave out matches, and keep declined ones: a number that drops would
	// tell the sender of a decline, which stays private.
	InterestsIn  int `json:"interests_in"`
	InterestsOut int `json:"interests_out"`
	Matches      int `json:"matches"`
	Posts        int `json:"posts"`
	Reactions    int `json:"reactions"` // on all their posts
}

// openSQL keeps the interests i of the profile p with someone who is there and
// not a match.
func openSQL(other string) string {
	return `i.status IN ('pending', 'declined') AND profile_visible(p.id, ` + other + `)
           AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.ended_at IS NULL
               AND m.profile_a_id = LEAST(p.id, ` + other + `) AND m.profile_b_id = GREATEST(p.id, ` + other + `))`
}

// statsSQL reads Stats for the profile p.
var statsSQL = `
       (SELECT count(*) FROM follows WHERE followed_profile_id = p.id),
       (SELECT count(*) FROM follows WHERE follower_profile_id = p.id),
       (SELECT count(DISTINCT i.from_profile_id) FROM interests i WHERE i.to_profile_id = p.id AND ` + openSQL("i.from_profile_id") + `),
       (SELECT count(DISTINCT i.to_profile_id) FROM interests i WHERE i.from_profile_id = p.id AND ` + openSQL("i.to_profile_id") + `),
       (SELECT count(*) FROM matches m WHERE m.ended_at IS NULL AND p.id IN (m.profile_a_id, m.profile_b_id)
           AND profile_visible(p.id, CASE WHEN m.profile_a_id = p.id THEN m.profile_b_id ELSE m.profile_a_id END)),
       (SELECT count(*) FROM posts WHERE profile_id = p.id AND hidden_at IS NULL),
       (SELECT count(*) FROM likes l JOIN posts po ON po.id = l.post_id WHERE po.profile_id = p.id AND po.hidden_at IS NULL)`

var (
	handleFormat = regexp.MustCompile(`^[a-z0-9_.]{3,25}\.lens$`)
	// Handles that could pass for us.
	reservedHandles = []string{"admin", "administrator", "help", "lensdm", "moderator", "official", "support", "team", "verified"}
	colombo         = mustLocation("Asia/Colombo")
)

func checkHandle(handle string) error {
	if !handleFormat.MatchString(handle) {
		return invalid("handle must be 3 to 25 letters, digits, dots or underscores, and then %s", usernameEnding)
	}
	return nil
}

func isReserved(handle string) bool {
	return slices.Contains(reservedHandles, strings.Trim(strings.TrimSuffix(handle, usernameEnding), "._"))
}

func mustLocation(name string) *time.Location {
	l, err := time.LoadLocation(name) // zones are built in: see internal/astrology
	if err != nil {
		panic(err)
	}
	return l
}

// clean trims s, collapses spaces and rejects control characters.
func clean(field, s string, limit int) (string, error) {
	s = strings.Join(strings.Fields(s), " ")
	if utf8.RuneCountInString(s) > limit {
		return "", invalid("%s is longer than %d characters", field, limit)
	}
	if strings.ContainsFunc(s, unicode.IsControl) {
		return "", invalid("%s contains characters that are not allowed", field)
	}
	return s, nil
}

func ageOn(born, now time.Time) int {
	now = now.In(colombo)
	age := now.Year() - born.Year()
	if now.Month() < born.Month() || (now.Month() == born.Month() && now.Day() < born.Day()) {
		age--
	}
	return age
}

func (in *Input) normalize(now time.Time) (born time.Time, err error) {
	in.Handle = strings.ToLower(strings.TrimSpace(in.Handle))
	if isReserved(in.Handle) {
		return born, errHandleTaken
	}
	for _, f := range []struct {
		name  string
		value *string
		limit int
	}{
		{"first_name", &in.FirstName, 50}, {"last_name", &in.LastName, 80}, {"community", &in.Community, 60},
		{"mother_tongue", &in.MotherTongue, 40}, {"education", &in.Education, 100}, {"job", &in.Job, 100}, {"city", &in.City, 60},
	} {
		if *f.value, err = clean(f.name, *f.value, f.limit); err != nil {
			return born, err
		}
	}
	if in.FirstName == "" {
		return born, invalid("first_name is required")
	}
	in.Bio = strings.TrimSpace(in.Bio) // line breaks are fine here
	if utf8.RuneCountInString(in.Bio) > 500 {
		return born, invalid("bio is longer than 500 characters")
	}
	if strings.ContainsRune(in.Bio, 0) {
		return born, invalid("bio contains characters that are not allowed")
	}
	if in.Gender != "female" && in.Gender != "male" {
		return born, invalid("gender must be female or male")
	}
	if in.HeightCM != nil && (*in.HeightCM < 100 || *in.HeightCM > 250) {
		return born, invalid("height_cm must be between 100 and 250")
	}
	if born, err = time.Parse(time.DateOnly, in.DateOfBirth); err != nil {
		return born, invalid("date_of_birth must look like 1998-05-31")
	}
	age := ageOn(born, now)
	if born.After(now) || age > maxAge {
		return born, invalid("date_of_birth is not a real date of birth")
	}
	if age < minAge {
		return born, errUnderage
	}
	return born, nil
}

// Save creates the person's profile, or replaces what is in it.
func (s *Service) Save(ctx context.Context, accountID, personID string, in Input) (Mine, error) {
	born, err := in.normalize(s.now())
	if err != nil {
		return Mine{}, err
	}
	var out Mine
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		// Locking the person makes two simultaneous saves take turns, and stops
		// a change slipping in while a reviewer approves them.
		var verified bool
		if err := tx.QueryRow(ctx, `SELECT verified_at IS NOT NULL FROM people WHERE id = $1 FOR UPDATE`, personID).Scan(&verified); err != nil {
			return err
		}
		id, err := profileOf(ctx, tx, accountID)
		switch {
		case errors.Is(err, errNoProfile):
			id, err = create(ctx, tx, accountID, personID, in, born)
		case err == nil:
			err = update(ctx, tx, id, verified, in, born)
		}
		if err != nil {
			return err
		}
		out, err = s.loadMine(ctx, tx, id)
		return err
	})
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.ConstraintName == "profiles_handle_key" {
		return Mine{}, errHandleTaken
	}
	return out, err
}

func create(ctx context.Context, tx pgx.Tx, accountID, personID string, in Input, born time.Time) (id string, err error) {
	if err := checkHandle(in.Handle); err != nil {
		return "", err
	}
	if err := tx.QueryRow(ctx, `
INSERT INTO profiles (person_id, handle, first_name, last_name, date_of_birth)
VALUES ($1, $2, $3, $4, $5) RETURNING id::text`, personID, in.Handle, in.FirstName, in.LastName, born).Scan(&id); err != nil {
		return "", err
	}
	seeking := "groom"
	if in.Gender == "male" {
		seeking = "bride"
	}
	b := &pgx.Batch{}
	b.Queue(`INSERT INTO profile_members (account_id, profile_id, role) VALUES ($1, $2, 'self')`, accountID, id)
	b.Queue(`INSERT INTO partner_preferences (profile_id, seeking) VALUES ($1, $2)`, id, seeking)
	b.Queue(`INSERT INTO settings (profile_id) VALUES ($1)`, id)
	b.Queue(`INSERT INTO profile_details (profile_id, gender, height_cm, community, mother_tongue, education, job, city, bio)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`, id, in.Gender, in.HeightCM, in.Community, in.MotherTongue, in.Education, in.Job, in.City, in.Bio)
	return id, tx.SendBatch(ctx, b).Close()
}

func update(ctx context.Context, tx pgx.Tx, id string, verified bool, in Input, born time.Time) error {
	var handle, first, last, gender string
	var oldBorn time.Time
	if err := tx.QueryRow(ctx, `
SELECT p.handle, p.first_name, p.last_name, p.date_of_birth, d.gender
FROM profiles p JOIN profile_details d ON d.profile_id = p.id WHERE p.id = $1`, id).Scan(&handle, &first, &last, &oldBorn, &gender); err != nil {
		return err
	}
	if verified && (first != in.FirstName || last != in.LastName || !oldBorn.Equal(born) || gender != in.Gender) {
		return errLocked
	}
	if in.Handle != handle { // the first accounts have usernames without the ending
		if err := checkHandle(in.Handle); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(ctx, `UPDATE profiles SET handle = $2, first_name = $3, last_name = $4, date_of_birth = $5 WHERE id = $1`,
		id, in.Handle, in.FirstName, in.LastName, born); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `
UPDATE profile_details SET gender = $2, height_cm = $3, community = $4, mother_tongue = $5, education = $6,
    job = $7, city = $8, bio = $9, updated_at = NOW() WHERE profile_id = $1`,
		id, in.Gender, in.HeightCM, in.Community, in.MotherTongue, in.Education, in.Job, in.City, in.Bio); err != nil {
		return err
	}
	if oldBorn.Equal(born) {
		return nil
	}
	return recomputeCharts(ctx, tx, id)
}

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

// profileOf returns the profile an account acts for.
func profileOf(ctx context.Context, db querier, accountID string) (id string, err error) {
	err = db.QueryRow(ctx, `SELECT profile_id::text FROM profile_members WHERE account_id = $1 AND role = 'self'`, accountID).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errNoProfile
	}
	return id, err
}

func (s *Service) loadMine(ctx context.Context, db querier, id string) (Mine, error) {
	var m Mine
	var born time.Time
	err := db.QueryRow(ctx, `
SELECT p.id::text, p.status, pe.verified_at IS NOT NULL, p.handle, p.first_name, p.last_name, p.date_of_birth, p.created_at,
       d.gender, d.height_cm, d.community, d.mother_tongue, d.education, d.job, d.city, d.bio, `+statsSQL+`
FROM profiles p JOIN people pe ON pe.id = p.person_id JOIN profile_details d ON d.profile_id = p.id
WHERE p.id = $1`, id).Scan(&m.ID, &m.Status, &m.Verified, &m.Handle, &m.FirstName, &m.LastName, &born, &m.CreatedAt,
		&m.Gender, &m.HeightCM, &m.Community, &m.MotherTongue, &m.Education, &m.Job, &m.City, &m.Bio,
		&m.Stats.Followers, &m.Stats.Following, &m.Stats.InterestsIn, &m.Stats.InterestsOut, &m.Stats.Matches, &m.Stats.Posts, &m.Stats.Reactions)
	if err != nil {
		return Mine{}, err
	}
	m.DateOfBirth, m.CreatedAt = born.Format(time.DateOnly), m.CreatedAt.UTC()
	m.Photos, err = s.photos(ctx, db, id)
	return m, err
}

// View returns a profile as viewerID may see it. Every reason for not seeing
// it gives the same errNotFound, so nobody can tell that they were blocked.
func (s *Service) View(ctx context.Context, viewerID, id string) (Public, error) {
	var p Public
	var born time.Time
	var last string
	err := s.pool.QueryRow(ctx, `
SELECT p.id::text, p.handle, p.first_name, p.last_name, p.date_of_birth, pe.verified_at IS NOT NULL,
       EXISTS (SELECT 1 FROM matches m WHERE m.ended_at IS NULL
               AND m.profile_a_id = LEAST(p.id, $2) AND m.profile_b_id = GREATEST(p.id, $2)),
       EXISTS (SELECT 1 FROM follows WHERE follower_profile_id = $2 AND followed_profile_id = p.id),
       EXISTS (SELECT 1 FROM muted_profiles WHERE profile_id = $2 AND muted_profile_id = p.id),
       fits_preferences($2, p.id),
       d.gender, d.height_cm, d.community, d.mother_tongue, d.education, d.job, d.city, d.bio, `+statsSQL+`
FROM profiles p JOIN people pe ON pe.id = p.person_id JOIN profile_details d ON d.profile_id = p.id
WHERE p.id = $1 AND profile_visible($2, p.id)`, id, viewerID).
		Scan(&p.ID, &p.Handle, &p.FirstName, &last, &born, &p.Verified, &p.Matched, &p.Followed, &p.Muted, &p.Fits,
			&p.Gender, &p.HeightCM, &p.Community, &p.MotherTongue, &p.Education, &p.Job, &p.City, &p.Bio,
			&p.Stats.Followers, &p.Stats.Following, &p.Stats.InterestsIn, &p.Stats.InterestsOut, &p.Stats.Matches, &p.Stats.Posts, &p.Stats.Reactions)
	if errors.Is(err, pgx.ErrNoRows) {
		return Public{}, errNotFound
	}
	if err != nil {
		return Public{}, err
	}
	p.Age = ageOn(born, s.now())
	if p.Matched {
		p.LastName = &last
	}
	photos, err := s.photos(ctx, s.pool, id)
	p.PhotoURLs = []string{}
	for _, ph := range photos {
		if ph.Status == photoApproved {
			p.PhotoURLs = append(p.PhotoURLs, ph.URL)
		}
	}
	return p, err
}
