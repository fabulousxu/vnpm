import Vnpm.Runtime.Cache
import Vnpm.Cache.Search
import Vnpm.Cache.Verify

namespace Tests.Cache

open Vnpm Vnpm.Cache

def run : IO Unit := do
  -- cacache/lib/entry-index.js uses append order, including null-integrity tombstones.
  let old : Entry := {key := "a", integrity := "first", time := 7}
  let new := {old with integrity := "new", time := 2}
  let other := {old with key := "b"}
  let removed := {new with integrity := ""}
  let es := [old, other, new]
  unless find "a" es == some new && (index es)["b"]? == some other &&
      (index (es ++ [removed]))["a"]? == none && find "a" (es ++ [removed, old]) == some old &&
      Entry.decode removed.encode.render == some removed do
    throw (IO.userError "cache chronology")
  for rows in [[], [old], [old, new], [old, new, removed], [old, removed, new]] do
    let a := index [other]
    let b := index [] (index rows a)
    let c := index [{other with key := "c"}] b
    unless c["a"]? == find "a" rows && c["b"]? == some other do
      throw (IO.userError "cache bucket isolation")
  IO.FS.withTempDir fun root => do
    for row in [old, other, new, removed, {other with integrity := ""}, old] do
      Runtime.DiskCache.insert root row
      let listing ← Runtime.DiskCache.entries root
      for key in ["a", "b", "missing"] do
        let direct ← Runtime.DiskCache.lookup root key
        unless listing[key]? == direct do throw (IO.userError "directory listing and cache lookup")
      unless listing[row.key]? == (some row).filter Entry.active do
        throw (IO.userError "expected latest bucket entry")
  unless validRow "x" "y" new.encode.render == none && validRow "x" "x" "{" == none &&
      content ⟨.sha512, "YQ==", ""⟩ == none && content ⟨.sha256, "../", ""⟩ == none do
    throw (IO.userError "corrupted index or path accepted")
  IO.println "Cache log replay, deletion, restoration and address checks passed."
  -- test/lib/commands/cache.js: "cache ls nonpublic registry" and ambiguous npx keys.
  let keys := ["ab", "abc", "abd", "f"]
  unless Search.expandKey keys "ab" == some "ab" && Search.expandKey keys "a" == none &&
      Search.expandKey keys "../" == none && Search.expandKey keys "abx" == none do
    throw (IO.userError "npx key resolution")
  let q : Search.Filter := ⟨"a", "a", SemVer.Range.parse "^1"⟩
  let pkg := requestKey "https://registry.npmjs.org/a"
  let v1 := pkg ++ "/-/a-1.0.0.tgz"
  let v2 := pkg ++ "/-/a-2.0.0.tgz"
  let custom := requestKey "https://mirror.invalid/dist/1"
  unless Search.matching q [pkg, v1, v2, custom] [custom, "absent"] == [pkg, v1, custom] do
    throw (IO.userError "cache key selection")
  IO.println "Cache listing, archive filtering and npx abbreviations passed."
  let stats := Stats.add {} (classify false "x" "x") 11
  let stats := ((stats.add (classify true "x" "y") 3).add (classify true "y" "y") 2).record false
  unless stats == ⟨1, 2, 2, 14, 1, 1, 0⟩ &&
      [0, 1, 10, 100, 1210, 2010, 10000].map seconds == ["0", "0.001", "0.01", "0.1", "1.21", "2.01", "10"] do
    throw (IO.userError "cache verification accounting")
  IO.println "Cache content verification, missing entries and byte accounting passed."

end Tests.Cache
