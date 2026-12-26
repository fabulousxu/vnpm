import Vnpm.Proofs.DocumentCache

namespace Tests.DocumentCache

open Vnpm Vnpm.Runtime Vnpm.Runtime.DocumentCache Vnpm.Runtime.Manifests

private def doc (name : String) (size : Nat) : Json := .obj [
  ("name", .str name), ("_contentLength", .num ⟨size, 0⟩)]

/-- workspaces/arborist/lib/packument-cache.js. A fresh read and a disk
    cache hit both supply a length. A missing size cannot occupy an entry. -/
def run : IO Unit := do
  unless heapFlags "--require preload --max-old-space-size=500 --max_semi_space_size=4" ==
      ["--max-old-space-size=500", "--max-semi-space-size=4"] &&
      (heapFlags "--max-old-space-size=x --other=8 --max-old-space-size=3=4").isEmpty do
    throw (IO.userError "Only numeric V8 heap settings may reach the metadata query")
  unless estimate 9999 == 19998 && estimate 10000 == 15000 && estimate 10001 == 15001 &&
      admissible 1600 100 && !admissible 1599 100 && !admissible 1600 0 &&
      admissible 16000000 999999 && !admissible 16000000 1000000 do
    throw (IO.userError "Document weight and entry limits")
  let start : Journal := {}
  let a := (start.record 2400 "a" (doc "a" 100)).2
  let b := (a.record 2400 "b" (doc "b" 100)).2
  let c := (b.record 2400 "c" (doc "c" 100)).2
  unless total c.order == 600 && c.documents.size == 3 do
    throw (IO.userError "Exact document cache budget")
  let hit := c.touch "a"
  let (evicted, d) := hit.record 2400 "d" (doc "d" 150)
  unless hit.order.map Slot.key == ["a","c","b"] && evicted == (false, ["b","c"]) &&
      d.order.map Slot.key == ["d","a"] && d.documents.size == 2 &&
      d.documents["a"]? == some (doc "a" 100) && d.documents["d"]? == some (doc "d" 150) do
    throw (IO.userError "Preserve hits and evict least recently used documents first")
  let (again, e) := d.record 2400 "b" (doc "b" 50)
  unless again == (true, []) && total e.order == 600 && !e.disposed.contains "b" do
    throw (IO.userError "Report disposal on the next store")
  let (replaced, f) := e.record 2400 "a" (doc "a" 5)
  unless replaced == (false, ["a"]) && f.order.map Slot.key == ["a","b","d"] &&
      total f.order == 410 && f.documents["a"]? == some (doc "a" 5) do
    throw (IO.userError "Replacing a document must remove its old weight")
  for invalid in [doc "a" 151, doc "a" 0, Json.obj []] do
    let (removed, g) := f.record 2400 "a" invalid
    unless removed == (true, ["a"]) && !g.documents.contains "a" && total g.order == 400 &&
        !((g.forget "a").1) && g.order.map Slot.key == ["b","d"] do
      throw (IO.userError "An uncacheable replacement clears the previous value")
  let (found, g) := f.forget "b"
  unless found && !g.documents.contains "b" && g.disposed.contains "b" &&
      g.order.map Slot.key == ["a","d"] && total g.order == 310 do
    throw (IO.userError "A failed fetch deletes the same key")
  IO.println "Document weights, LRU ordering, replacements, disposal and miss cleanup passed."

end Tests.DocumentCache
