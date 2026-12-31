import Vnpm.Commands.Query
import Vnpm.Graph.Query.Evaluate

namespace Tests.Selector

open Vnpm Graph Graph.Query

def run : IO Unit := do
  -- query-selector-all.js uses Unicode default lowercasing, not package-name NFKD.
  let m : Matcher := {property := "description", op := "=", value := "ος", insensitive := true}
  unless m.accepts (.str "ΟΣ") && !m.accepts (.str "οσ") &&
      !({m with insensitive := false} : Matcher).accepts (.str "ΟΣ") &&
      !({m with value := "a"} : Matcher).accepts (.str "Ａ") &&
      ({m with value := "i̇"} : Matcher).accepts (.str "İ") do
    throw (IO.userError "selector case rules")
  let values := ["z","é","a","\x000","\x001"]
  let .ok rankReply := Json.parse "[[0,0,3],[0,0,1],[0,0,0],[0,0,2],[0,0,2]]" |
    throw (IO.userError "selector ranking fixture")
  let runOrder := fun (items : List String) (rank : Collation Id) =>
    (Id.run ((ordered items (some rank)).run.run {})).1
  let .ok ranked := runOrder values (fun xs =>
      if xs == ["z","é","a","undefined","undefined"] then .ok rankReply else .error "unexpected input") |
    throw (IO.userError "selector ranking input")
  unless ranked == ["a","é","\x000","\x001","z"] do
    throw (IO.userError "selector ranks and stable synthetic locations")
  let .ok localOrder := runOrder ["z","a"] (fun _ => .error "unexpected request") |
    throw (IO.userError "ASCII selector ranking")
  unless localOrder == ["a","z"] do throw (IO.userError "ASCII selector sort")
  for bad in [Json.null,.arr [],.arr [.str "3"],.arr [.arr [.num ⟨0,0⟩,.num ⟨0,0⟩,.num ⟨1,0⟩]]] do
    let .error _ := runOrder ["é"] (fun _ => .ok bad) |
      throw (IO.userError "invalid selector ranks accepted")
  let .error failure := runOrder values (fun _ => .error "unavailable") |
    throw (IO.userError "selector rank failure ignored")
  unless failure.message == "unavailable" do throw (IO.userError "selector rank failure changed")
  -- workspaces/arborist/test/query-selector-all.js: recursive trees, nested :has, :attr and :semver.
  let pkg := Json.obj [("name", .str "a"), ("version", .str "1.1.0"), ("dependencies", .obj [("a", .str "*")]),
    ("authors", .arr [.obj [("name", .str "A, B")]]), ("engines", .obj [("node", .str ">=18")])]
  let root := Json.obj [("dependencies", .obj [("a", .str "1"), ("missing", .str "^2")])]
  let a := "node_modules/a"
  let .ok tree := Tree.build {root := "/p", home := "/home"}
      [Node.create "/p" "" root, Node.create "/p" a pkg] | throw (IO.userError "query graph")
  let ctx := context tree
  for q in ["#a > #a", ":root > :has(> #a)", "#a #a", "[name=a], #a",
            ":attr(authors,:attr([name=\"a, b\" i]))", ":semver(19.0.0,:attr(engines,[node]))"] do
    let .ok [loc] := select ctx "" q | throw (IO.userError ("no unique match for " ++ q))
    unless loc == a do throw (IO.userError ("unexpected result for " ++ q))
  for q in [":is()",":has()",":not",",#none",":has(:scope)"] do
    let .ok result := select ctx "" q | throw (IO.userError ("unexpected rejection of " ++ q))
    unless result == ["", a] do throw (IO.userError ("lost initial items for " ++ q))
  for q in [":not()",":is",":has","#none, ","#none, > #a",":has(#none, > #a)"] do
    let .ok [] := select ctx "" q | throw (IO.userError ("unexpected items for " ++ q))
  for (q, expected) in [(":deduped", [a]), (":empty", []), (":invalid", []),
      (".prod:deduped", [a]), (":private", []), (":overridden", []), (".bundled, .workspace", [])] do
    let .ok found := select ctx "" q | throw (IO.userError ("filter evaluation " ++ q))
    unless found == expected do throw (IO.userError ("filter result " ++ q))
  let .ok [later] := select ctx "" "#none, #a" | throw (IO.userError "new simple selector")
  unless later == a do throw (IO.userError "later group simple selector")
  let .ok [loc] := select ctx "" ":missing" | throw (IO.userError "missing selector")
  unless synthetic loc && !tree.nodes.contains loc do throw (IO.userError "missing node identity")
  -- query-selector-all.js missingPseudo creates a new object per call,
  -- whereas repeated inventory nodes and shared inputs keep their identity.
  for (query, expected) in [
      (":missing, :missing", [loc,loc]), (":missing:not(:missing)", [loc]),
      (":missing ~ :missing", [loc]), (":missing:has(:root)", [loc]),
      (":missing:has(:type(registry))", [loc]), (":missing:has(:type(file))", []),
      (":missing:type(registry):root", []), (":missing,#a,#a", [a,loc])] do
    let .ok result := select ctx "" query | throw (IO.userError ("missing query " ++ query))
    unless result == expected do throw (IO.userError ("result identities " ++ query))
  for (query, message) in [
      (":is(:missing)", "Cannot destructure property 'location' of 'node.target' as it is undefined."),
      (":is(:missing):empty", "Cannot read properties of undefined (reading 'size')"),
      (":is(:missing):private", "Cannot read properties of undefined (reading 'private')"),
      (":is(:missing):deduped", "Cannot read properties of undefined (reading 'edgesIn')"),
      (":missing:type(registry):private", "Cannot read properties of null (reading 'package')"),
      (":missing:type(registry)", "Cannot read properties of null (reading 'target')"),
      (":missing:type(registry), #a", "Cannot read properties of null (reading 'location')"),
      (":missing:path(**)", "Cannot read properties of null (reading 'replace')")] do
    let .error failure := select ctx "" query | throw (IO.userError ("expected query error " ++ query))
    unless failure.message == message do throw (IO.userError ("query error order " ++ query))
  let .error err := select ctx "" ".no-such-kind" | throw (IO.userError "unknown dependency type")
  unless err.code == "EQUERYNODEPTYPE" do throw (IO.userError "incorrect selector error")
  -- test/lib/commands/query.js: store ranking, duplicate target and expectations.
  let target := "node_modules/.store/a/node_modules/a"
  let canonical := Node.create "/p" target pkg
  let top := Node.create "/p" a pkg (some target)
  let internal := Node.create "/p" "node_modules/.store/b/node_modules/a" pkg (some target)
  let result := [internal, canonical, top, canonical].foldl Response.add {}
  unless result.rows.toList.map (·.location) == [a] &&
      QueryCommand.expectResults true 0 == some "Expected results, got 0" &&
      (QueryCommand.expectResults false 0).isNone do
    throw (IO.userError "query physical deduplication or result count")
  let .ok _ 2 := selectWithWarnings ctx "" ":has(:semver())" 0 |
    throw (IO.userError "per-node deprecated selector warnings")
  -- npm query :outdated: one lookup per group, both incoming edges included.
  let doc := Json.obj [("versions", .obj [("2.0.0", .obj []), ("1.1.0", .obj []), ("1.2.0", .obj [])])]
  let calls ← IO.mkRef ([] : List String)
  let fetch : Lookup IO := fun name => do
    calls.modify (name :: ·)
    return (Updates.releases doc none, "")
  let (answer, _) ← (response ctx fetch [""] ":outdated(in-range):outdated(out-of-range)").run.run {}
  let .ok [row] := answer | throw (IO.userError "both in-range and out-of-range upgrades")
  let data := row.get "queryContext"
  let info := data.get "outdated"
  unless (← calls.get) == ["a"] && data.get "versions" == .arr [.str "1.1.0", .str "1.2.0", .str "2.0.0"] &&
      (info.get "inRange").items.length == 2 && (info.get "outOfRange").items.length == 1 do
    throw (IO.userError "query version cache, sorting and incoming edge classification")
  let times := Json.obj [("1.2.0", .str "1970-01-01"), ("2.0.0", .str "2000-01-01")]
  let .ok [only] := Updates.releases (doc.set "time" times) (some 0) |
    throw (IO.userError "query publication filter")
  unless only.raw == "1.2.0" do throw (IO.userError "exclude missing time under an active cutoff")
  IO.println "Local graph selectors, cycles, attributes and missing nodes passed."

end Tests.Selector
