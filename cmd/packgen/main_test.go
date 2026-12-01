package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"
)

// TestBuildCoreZip pins the prebuilt zip's contract: a GitHub-archive
// layout (every entry under "<repo>-master/", the prefix the client
// strips), the manifest and labels inside, and a skip when the bytes did
// not change.
func TestBuildCoreZip(t *testing.T) {
	repo := t.TempDir()
	if err := os.MkdirAll(filepath.Join(repo, "sounds", "cat"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "sounds", "cat", "a.m4a"), []byte("A"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "manifest.json"), []byte(`{"version":1}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "labels.json"), []byte(`{}`), 0o644); err != nil {
		t.Fatal(err)
	}
	files := []manifestFile{{ID: "cat/a", Path: "sounds/cat/a.m4a", Size: 1, SHA256: "x"}}

	changed, err := buildCoreZip(repo, files)
	if err != nil || !changed {
		t.Fatalf("first build: changed=%v err=%v", changed, err)
	}
	if _, err := os.Stat(filepath.Join(repo, "core.zip.tmp")); err == nil {
		t.Fatal("temp zip left behind")
	}

	names := map[string][]byte{}
	zr, err := zip.OpenReader(filepath.Join(repo, "core.zip"))
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range zr.File {
		rc, err := e.Open()
		if err != nil {
			t.Fatal(err)
		}
		buf := &bytes.Buffer{}
		if _, err := buf.ReadFrom(rc); err != nil {
			t.Fatal(err)
		}
		rc.Close()
		names[e.Name] = buf.Bytes()
	}
	zr.Close() // release the file before any rebuild renames over it
	if len(names) != 3 {
		t.Fatalf("zip holds %d entries, want 3: %v", len(names), names)
	}
	if string(names["vibe-time-sound-master/sounds/cat/a.m4a"]) != "A" {
		t.Fatalf("sound bytes = %q", names["vibe-time-sound-master/sounds/cat/a.m4a"])
	}
	for _, rel := range []string{"manifest.json", "labels.json"} {
		if _, ok := names["vibe-time-sound-master/"+rel]; !ok {
			t.Fatalf("%s missing from the zip", rel)
		}
	}

	// Unchanged contents: no rewrite, and the old bytes survive.
	if changed, err := buildCoreZip(repo, files); err != nil || changed {
		t.Fatalf("rebuild without changes: changed=%v err=%v", changed, err)
	}

	// A changed sound rebuilds the zip with the new bytes.
	if err := os.WriteFile(filepath.Join(repo, "sounds", "cat", "a.m4a"), []byte("A-version-2"), 0o644); err != nil {
		t.Fatal(err)
	}
	if changed, err := buildCoreZip(repo, files); err != nil || !changed {
		t.Fatalf("rebuild after change: changed=%v err=%v", changed, err)
	}
	zr2, err := zip.OpenReader(filepath.Join(repo, "core.zip"))
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, e := range zr2.File {
		if e.Name != "vibe-time-sound-master/sounds/cat/a.m4a" {
			continue
		}
		rc, err := e.Open()
		if err != nil {
			t.Fatal(err)
		}
		buf := &bytes.Buffer{}
		if _, err := buf.ReadFrom(rc); err != nil {
			t.Fatal(err)
		}
		rc.Close()
		if buf.String() != "A-version-2" {
			t.Fatalf("zip's sound bytes = %q, want the new version", buf.String())
		}
		found = true
	}
	zr2.Close()
	if !found {
		t.Fatal("sound entry missing from the rebuilt zip")
	}
}

// TestBuildCoreZipDeterministic pins byte-for-byte determinism: two builds
// from the same tree produce the same zip, so the skip logic and HF's LFS
// content dedup both hold across machines.
func TestBuildCoreZipDeterministic(t *testing.T) {
	build := func() string {
		repo := t.TempDir()
		os.MkdirAll(filepath.Join(repo, "sounds", "cat"), 0o755)
		os.WriteFile(filepath.Join(repo, "sounds", "cat", "a.m4a"), []byte("A"), 0o644)
		os.WriteFile(filepath.Join(repo, "manifest.json"), []byte(`{"version":1}`), 0o644)
		os.WriteFile(filepath.Join(repo, "labels.json"), []byte(`{}`), 0o644)
		if _, err := buildCoreZip(repo, []manifestFile{{ID: "cat/a", Path: "sounds/cat/a.m4a"}}); err != nil {
			t.Fatal(err)
		}
		data, err := os.ReadFile(filepath.Join(repo, "core.zip"))
		if err != nil {
			t.Fatal(err)
		}
		return hex.EncodeToString(sum256(data))
	}
	if build() != build() {
		t.Fatal("two builds of the same tree differ")
	}
}

func sum256(data []byte) []byte {
	s := sha256.Sum256(data)
	return s[:]
}
