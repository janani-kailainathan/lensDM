package database

import (
	"testing"
	"testing/fstest"
)

func TestLoadMigrations(t *testing.T) {
	file := &fstest.MapFile{Data: []byte("SELECT 1;")}
	for name, tc := range map[string]struct {
		files []string
		ok    bool
	}{
		"in order":  {[]string{"0001_a.sql", "0002_b.sql"}, true},
		"gap":       {[]string{"0001_a.sql", "0003_c.sql"}, false},
		"duplicate": {[]string{"0001_a.sql", "0001_b.sql"}, false},
		"bad name":  {[]string{"1-first.sql"}, false},
	} {
		fsys := fstest.MapFS{}
		for _, f := range tc.files {
			fsys["m/"+f] = file
		}
		if _, err := loadMigrations(fsys, "m"); (err == nil) != tc.ok {
			t.Errorf("%s: err = %v, want ok=%v", name, err, tc.ok)
		}
	}
	if _, err := loadMigrations(migrationFiles, "migrations"); err != nil {
		t.Errorf("real migrations: %v", err)
	}
}
