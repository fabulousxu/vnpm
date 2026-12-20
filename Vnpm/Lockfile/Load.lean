import Vnpm.Lockfile.Conflict
import Vnpm.Package.Update

namespace Vnpm.Lockfile

open Package Update

def defaultVersion : Nat := 3
def maxVersion : Nat := 4

structure Options where
  hidden : Bool := false
  requested : Option Nat := none
  deriving Repr, BEq

def Options.filename (opts : Options) : String :=
  if opts.hidden then "node_modules/.package-lock.json" else "package-lock.json"

structure Error where
  code : String
  message : String
  deriving Repr, BEq

structure Input where
  data : Json := .obj []
  loaded : Bool := false
  opened : Bool := true
  layout : Option Layout := none
  loadingError : Option Error := none
  hasYarn : Bool := false
  yarnRaw : String := ""
  deriving Repr, BEq

structure State extends Input where
  options : Options
  originalVersion : Option Json
  version : Json
  ancient : Bool
  needsLegacy : Bool
  extensions : Option Json
  npmExtension : Option Json
  deriving Repr, BEq

def State.packages (s : State) : Json := s.data.get "packages"
def State.dependencies (s : State) : Json := s.data.get "dependencies"

def parse (raw : String) : Input :=
  match Conflict.decode (if raw.isEmpty then "{}" else raw) with
  | .error reason => { loadingError := some ⟨"EJSONPARSE", reason⟩ }
  | .ok (.null, _) =>
    { loadingError := some ⟨"", "Cannot destructure 'packageJSONData' as it is null."⟩ }
  | .ok (data, layout) =>
    let formatted := match data with
      | .obj _ | .arr _ => some layout
      | _ => none
    { data := .obj (entries data), loaded := !raw.isEmpty, layout := formatted }

def numericVersion : Json → Lean.JsonNumber
  | .num v => v
  | .str text =>
    match Json.parse text with
    | .ok (.num v) => v
    | _ => (text.trimAscii.toString.toNat?.getD 0 : Nat)
  | _ => 0

def unsupported (version : Json) : Bool :=
  decide (numericVersion version > (maxVersion : Lean.JsonNumber))

def chooseVersion (opts : Options) (input : Json) : Json :=
  if opts.hidden then .num defaultVersion
  else if let some v := opts.requested.filter (· != 0) then .num v
  else if truthy input && input != .num 1 then input
  else .num defaultVersion

def table (value : Json) : Json := if truthy value then value else .obj []

def envelope (data version : Json) : Json :=
  let out := (data.set "lockfileVersion" version).set "requires" (.bool true)
  let packages := data.get "packages"
  let dependencies := data.get "dependencies"
  let out := out.set "packages" (table packages)
  out.set "dependencies" (table dependencies)

def tooNew (version : Json) : Error :=
  ⟨"ELOCKFILEVERSION", s!"Unsupported lockfileVersion {Inspect.asString version}. " ++
    s!"This npm only supports up to {maxVersion}. Please upgrade npm."⟩

/-- Header selection precedes legacy dependency expansion. A future format is
    fatal even when the caller asks to emit an older version. -/
def load (opts : Options) (input : Input) : Except Error State := do
  let data := input.data
  let original := data.get "lockfileVersion"
  if unsupported original then throw (tooNew original)
  let version := chooseVersion opts original
  let root := (data.get "packages").get ""
  return { input with
    options := opts
    data := envelope data version
    originalVersion := data.get? "lockfileVersion"
    version
    ancient := input.loaded && decide (numericVersion original < 2) && !(truthy (data.get "requires"))
    needsLegacy := truthy (data.get "dependencies") && !truthy (data.get "packages")
    extensions := (root.get? "packageExtensionsHash").filter truthy
    npmExtension := (root.get? "npmExtensionHash").filter truthy }

def requireVirtual (state : State) : Except Error State :=
  if state.loaded then .ok state
  else .error ⟨"ENOLOCK", "loadVirtual requires existing package-lock.json file"⟩

end Vnpm.Lockfile
