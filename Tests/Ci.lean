import Lean.Data.Json
import Vnpm.Install.Ci
import Vnpm.Runtime.ExtensionHash

namespace Tests.Ci

open Vnpm Vnpm.Install.Ci

def item (pair : String × Vnpm.Json) : Item :=
  let (loc, obj) := pair
  ⟨loc, obj.text "name", obj.text "version", (obj.get? "patched").filter Package.Update.truthy⟩

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Vnpm.Json.parse text | return .null
  let records := (d.get "locked").fields
  let old := Std.HashMap.ofList (records.map fun x => (x.1, item x))
  let want := (d.get "ideal").fields.map item
  let ns := records.map fun (loc, x) =>
    let pkg := Vnpm.Json.obj [("name", x.get "packageName"), ("version", x.get "version")]
    {Graph.Node.create "/app" loc pkg with
      name := x.text "name", workspace := x.get "isWorkspace" == .bool true,
      extensionApplied := (x.get? "packageExtensionsApplied").filter Package.Update.truthy}
  let observed := fun k => (d.get? k).filter Package.Update.truthy
  let ext := packageExtensions (observed "ext") ((observed "wanted").bind (·.string?)) (d.get? "rules") ns
  let hasProvenance := records.any fun (_, n) => Package.Update.truthy (n.get "npmExtensionApplied")
  let npm := npmExtension (observed "npm") ((observed "file").bind (·.string?)) hasProvenance
  return Lean.toJson [inventory old want, ext, npm]

def file (text : String) : IO Lean.Json := do
  let .ok d := Vnpm.Json.parse text | throw (IO.userError "invalid extension fixture")
  match ← Runtime.Extension.fingerprint (d.text "root") (d.text "file") with
  | .error e => return Lean.toJson [e.code,e.message]
  | .ok hash => return Lean.toJson hash

def run : IO Unit := do
  let old := Item.mk "node_modules/a" "a" "1.0.0" (some (.obj [("path", .str "old.patch")]))
  let next := {old with version := "2.0.0", patched := none}
  let records := Std.HashMap.ofList [(old.location, old)]
  let errors := inventory records [next]
  unless errors == ["Invalid: lock file's a@1.0.0 does not satisfy a@2.0.0",
      "Invalid: lock file records a patch for a@1.0.0 that package.json no longer declares"] do
    throw (IO.userError "ci validation missed patch or version error")
  let .error _ := cleanup errors false ["/app"] | throw (IO.userError "ci could clear an invalid root")
  let .ok [] := cleanup [] true ["/app"] | throw (IO.userError "ci dry run could clean")
  let .ok ["/app"] := cleanup (inventory records [old]) false ["/app"] |
    throw (IO.userError "ci refused a valid root")
  IO.println "ci lockfile, patch diagnostics and cleanup authorization passed."

end Tests.Ci
