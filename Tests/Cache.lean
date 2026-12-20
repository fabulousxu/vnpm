import Vnpm.Runtime.Cache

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
  unless validRow "x" "y" new.encode.render == none && validRow "x" "x" "{" == none &&
      content ⟨.sha512, "YQ==", ""⟩ == none && content ⟨.sha256, "../", ""⟩ == none do
    throw (IO.userError "corrupted index or path accepted")
  IO.println "Cache log replay, deletion, restoration and address checks passed."

end Tests.Cache
