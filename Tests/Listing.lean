import Vnpm.Commands.List

namespace Tests.Listing

open Vnpm Vnpm.Graph Vnpm.Graph.Listing

private def ranking : IO Unit := do
  let items : List Item := [{name := "first", pkgid := "É@1"}, {name := "next", pkgid := "e\u0301@1"},
    {name := "a", pkgid := "a@*"}]
  let ids := items.map (·.pkgid)
  let parse := fun raw => (Json.parse raw).toOption.bind (rankTable ids)
  for invalid in ["null","{}","[]","[[0,0,0]]","[[0,0,0],[0,0,0],[0,0,0],[0,0,0]]",
      "[[0,0,0],[0,0,1],[0,0,3]]", "[[0,0,0],[0,0,1],[1,0,2]]",
      "[[0,0,0],[0,0,1],[0,1,2]]", "[[0,0,0],[0,0,1],[0,0,-1]]",
      "[[0,0,0],[0,0,1],[0,0,0.5]]", "[[0,0,0],[0,0,1],[0,0,\"2\"]]",
      "[[0,0,0],[0,0,1],null]", "[[0,0,0],[0,0,1],[0,2]]"] do
    let .ok data := Json.parse invalid | throw (IO.userError "malformed rank fixture")
    unless (rankTable ids data).isNone do throw (IO.userError "accepted malformed listing ranks")
  let some ranks := parse "[[0,0,1],[0,0,1],[0,0,0]]" | throw (IO.userError "missing valid ranks")
  let some ordered := childrenInOrder (some ranks) items | throw (IO.userError "ranked order")
  unless ordered.map (·.name) == ["a","first","next"] &&
      (childrenInOrder (some (ranks.erase "É@1")) items).isNone do
    throw (IO.userError "rank tie order or missing lookup")

def run : IO Unit := do
  ranking
  -- test/lib/commands/ls.js: dedupe logical cycles, missing optional packages,
  -- filtering, and the depth of an explicitly selected package.
  let make := Node.create "/p"
  let deps := fun name => Json.obj [("dependencies", .obj [(name, .str "*")])]
  let root := make "" ((deps "a").set "optionalDependencies" (.obj [("x", .str "1")]))
  let nodes := [root, make "node_modules/a" (deps "b"), make "node_modules/b" (deps "a")]
  let .ok t := Tree.build {root := "/p", home := "/home"} nodes |
    throw (IO.userError "listing fixture")
  let .ok s := collect t {all := true} | throw (IO.userError "listing cycle")
  unless s.items.toList.map Item.name == ["p", "a", "x", "b", "a"] &&
      s.items.back?.any (·.deduped) && s.problems.isEmpty do
    throw (IO.userError "listing expansion or optional problem")
  let .ok shallow := collect t {depth := some 0, args := ["b"]} |
    throw (IO.userError "shallow filter")
  unless shallow.items.size == 3 && !shallow.items.any (·.included) do
    throw (IO.userError "explicit filter depth")
  let .ok matchB := collect t {args := ["b"]} | throw (IO.userError "package filter")
  let some (out, visible) := CLI.Listing.assemble matchB (CLI.Listing.jsonItem false [] false) |
    throw (IO.userError "filtered tree")
  unless visible && ((out.get "dependencies").get "a").get "dependencies" ==
      .obj [("b", .obj [("overridden", .bool false)])] &&
      CLI.Listing.parseable matchB false == "/p/node_modules/b" do
    throw (IO.userError "ancestor display and parseable selection")
  IO.println "Listing depth, deduplication, optional errors and filter ancestry passed."

end Tests.Listing
