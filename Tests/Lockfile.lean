import Vnpm.Runtime.Lockfile
import Vnpm.Runtime.SaveLock

namespace Tests.Lockfile

open Vnpm Vnpm.Lockfile

def run : IO Unit := do
  -- workspaces/arborist/test/shrinkwrap.js: reset, future versions, malformed files, ancient locks.
  let .ok empty := load {} (parse "") | throw (IO.userError "missing lock")
  let .ok corrupt := load {} (parse "{") | throw (IO.userError "bad lock")
  unless !empty.loaded && empty.loadingError.isNone && !corrupt.loaded &&
      (corrupt.loadingError.map (·.code)) == some "EJSONPARSE" &&
      (requireVirtual corrupt).toOption.isNone do throw (IO.userError "virtual lock prerequisites")
  let .ok legacy := load {} (parse "{\"lockfileVersion\":1,\"dependencies\":{}}") |
    throw (IO.userError "legacy lock")
  unless legacy.ancient && legacy.needsLegacy && legacy.version == .num 3 &&
      legacy.originalVersion == some (.num 1) do throw (IO.userError "legacy version inference")
  let .error err := load { requested := some 1 } (parse "{\"lockfileVersion\":5}") |
    throw (IO.userError "future lock accepted")
  unless err.code == "ELOCKFILEVERSION" do throw (IO.userError "wrong lock version error")
  let raw := "{\n<<<<<<< ours\n\"v\": 1,\n=======\n\"remote\":2,\n>>>>>>> end\n\"lockfileVersion\":4\n}"
  let .ok merged := load {} (parse raw) | throw (IO.userError "conflicted lock")
  unless merged.loaded && merged.version == .num 4 && merged.data.get "v" == .num 1 &&
      merged.data.get "remote" == .num 2 do throw (IO.userError "lock conflict data")
  IO.println "Lock sources, header normalization, conflicts and future versions passed."
  -- test/shrinkwrap.js 'load a legacy shrinkwrap without a package.json' and nested resolution.
  let deps := Json.obj [("a", .obj [("version", .str "1.0.0"),
      ("requires", .obj [("b", .str "^2"), ("c", .str "*")]),
      ("dependencies", .obj [("b", .obj [("version", .str "2.0.0"), ("optional", .bool true)])])]),
    ("b", .obj [("version", .str "1.0.0")]), ("link", .obj [("version", .str "file:dir")])]
  let raw := Json.obj [("lockfileVersion", .num 1), ("dependencies", deps)]
  let .ok before := load {} (parse raw.render) | throw (IO.userError "old header")
  let ctx : Package.Spec.Context := ⟨"/project", "/home"⟩
  let .ok after := Legacy.convert ctx (.obj []) before | throw (IO.userError "old conversion")
  let parent := after.packages.get "node_modules/a"
  unless (parent.get "optionalDependencies").text "b" == "^2" &&
      (parent.get "dependencies").text "c" == "*" &&
      (after.packages.get "node_modules/link").text "resolved" == "dir" &&
      (after.packages.get? "dir").isSome && !after.needsLegacy do
    throw (IO.userError "legacy link or nearest dependency")
  IO.println "Legacy dependency conversion, nested version and missing-edge tests passed."
  let pkg := Json.obj [("node_modules/a", .obj [])]
  let input : Input := { loaded := true, data := .obj [("packages", pkg)] }
  let fresh := Hidden.check input 100 [.directory "node_modules/a" 110]
  let late := Hidden.check input 100 [.directory "node_modules/a" 111]
  let incomplete := Hidden.check input 100 [.seen ""]
  unless fresh.loaded && !late.loaded && !incomplete.loaded &&
      late.data == .obj [] && incomplete.loadingError.isSome do
    throw (IO.userError "hidden lock timestamp tolerance or missing package")
  IO.println "Hidden lock freshness and inventory checks passed."
  let changed := "{\"lockfileVersion\":2,\"packages\":{\"\":{\"packageExtensionsHash\":\"x\"}}}"
  let .ok ordinary := load {} (parse changed) | throw (IO.userError "extension header")
  let .ok hidden := load { hidden := true } (parse changed) | throw (IO.userError "internal lock")
  unless outputVersion ordinary == .num 4 && outputVersion hidden == .num 3 &&
      (commit ordinary).get? "dependencies" == none &&
      ((commit hidden).get "packages").fields.isEmpty &&
      !(stringify ordinary .compact).endsWith "\n" do
    throw (IO.userError "manifest extension version or serialization")
  let .ok roundtrip := load {} (parse (stringify ordinary)) | throw (IO.userError "read saved lock")
  unless stringify roundtrip == stringify ordinary do throw (IO.userError "lock roundtrip")
  -- shrinkwrap.js save and json-stringify-nice's recursive object ordering.
  let fields : Json.Fields := [("z",.str "one"), ("é",.str "two"), ("e\u0301",.str "three"),
      ("name",.str "root"), ("arr",.arr []), ("a",.obj [])]
  let outer := Json.obj [("rows",.arr [.obj fields]), ("only-a-value",.str "Ω")]
  let keys := orderNames outer
  unless keys == fields.map Prod.fst && (checkedCanonical none outer).isNone do
    throw (IO.userError "missed a nested group or sent a non-key value")
  let rank := fun (n : Nat) => Json.arr [.num 0,.num 0,.num ⟨Int.ofNat n,0⟩]
  let some table := NameOrder.table? keys (.arr ([4,2,2,3,1,0].map rank)) |
    throw (IO.userError "bad lock rank fixture")
  let some ordered := checkedCanonical (some table) outer |
    throw (IO.userError "lock sorting failed with complete ranks")
  let some row := (ordered.get "rows").items.head? | throw (IO.userError "nested array lost")
  unless row.fields.map Prod.fst == ["name","arr","é","e\u0301","z","a"] &&
      row.text "e\u0301" == "three" && (checkedCanonical (some (table.erase "a")) outer).isNone do
    throw (IO.userError "incorrect lock order, key collision or incomplete ranks")
  let clean := Json.obj [("x",.arr [.obj [("version",.num 1),("name",.str "é")]])]
  unless (orderNames clean).isEmpty && checkedCanonical none clean == some (canonical clean) do
    throw (IO.userError "local collation should not inspect values")
  IO.println "Lockfile serialization, extensions and roundtrip passed."

end Tests.Lockfile
