import Vnpm.Audit.Bulk

namespace Tests.AuditBulk

open Vnpm Audit.Bulk Graph

def run : IO Unit := do
  let make := fun (loc name version : String) =>
    Node.create "/fixture" loc (.obj [("name",.str name),("version",.str version)])
  let nodes := [make "" "project" "1",make "node_modules/a" "real" "1.2.3",
    make "node_modules/b" "other" "2.0.0",make "node_modules/alias" "real" "1.2.3",
    make "node_modules/x" "real" "1.0.0",make "node_modules/missing" "missing" "",
    make "packages/local" "local" "1.0.0",
    Node.create "/fixture" "node_modules/local" (.obj [("name",.str "local"),("version",.str "1.0.0")])
      (some "packages/local")]
  let .ok t := Tree.build {root := "/fixture",home := "/home"} nodes |
    throw (IO.userError "bulk tree")
  let .ok s := scope t [] {} | throw (IO.userError "bulk selection")
  let expected := Json.obj [("real",.arr [.str "1.2.3",.str "1.0.0"]),("other",.arr [.str "2.0.0"])]
  unless payload s == expected do throw (IO.userError "bulk version grouping, link and target exclusion")
  -- dedupe.js: preserve the first occurrence of a promoted package's
  -- name, while looking up versions and eligibility only in the new tree.
  let prior := {s with priorNames := ["gone","other","other","missing","local"]}
  let ordered := Json.obj [("other",.arr [.str "2.0.0"]),("real",.arr [.str "1.2.3",.str "1.0.0"])]
  unless (payload prior).render == ordered.render &&
      payload {prior with allowed := Std.HashSet.ofList ["node_modules/x"]} ==
        .obj [("real",.arr [.str "1.0.0"])] do
    throw (IO.userError "Historical names changed live audit membership or version order")
  unless payload {s with allowed := Std.HashSet.ofList ["node_modules/b"]} ==
      .obj [("other",.arr [.str "2.0.0"])] do throw (IO.userError "workspace selection")
  let called ← IO.mkRef 0
  let send := fun (req : Registry.Http.Request) (data : ByteArray) => do
    unless !req.cache && req.url == "https://registry.invalid/sub" ++ endpoint &&
        data == expected.render.toUTF8 do throw (IO.userError "bulk request")
    called.modify (·+1)
  let ask := fun on off sel => query on off "https://registry.invalid/sub/" sel send
  discard (ask false false s)
  discard (ask true true s)
  discard (ask true false {s with allowed := Std.HashSet.ofList ["missing"]})
  discard (ask true false s)
  unless (← called.get) == 1 do throw (IO.userError "disabled audit contacted registry")
  for bad in [Json.null,.bool false,.obj [],.arr [.null]] do
    if (advisories (.obj [("a",bad)])).isOk then throw (IO.userError "malformed advisory group")
  IO.println "Audit payload, alias grouping, links, empty, offline and disabled checks passed."

end Tests.AuditBulk
