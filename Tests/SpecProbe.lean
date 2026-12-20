import Vnpm.Package.Spec.Registry
import Lean.Data.Json

namespace Tests.SpecProbe

open Vnpm.Package Vnpm.Package.Spec

def name (text : String) : Lean.Json :=
  .arr #[Lean.toJson (Name.validOld text), Lean.toJson (Name.validNew text),
    Lean.toJson (Name.errors text), Lean.toJson (Name.warnings text)]

def either (x : Except Error String) : Lean.Json :=
  match x with
  | .ok text => Lean.toJson ["ok", text]
  | .error err => Lean.toJson ["error", err.code, err.message]

def requestFields (req : Request) : Lean.Json :=
  Lean.toJson [some req.raw, req.name, req.scope?, req.escapedName?, some req.rawSpec]

def requestFrom (text : String) : Except Error Request :=
  match text.splitOn "\x00" with
  | [arg] => parseRequest arg
  | [name, spec] => request (some name) spec
  | _ => .error ⟨"", "invalid fixture"⟩

def registrySpec (text : String) : Lean.Json := Id.run do
  let req ← match requestFrom text with
    | .error err => return either (.error err)
    | .ok req => pure req
  let kind ← match registry req with
    | .error err => return either (.error err)
    | .ok kind => pure kind.type
  let fetch := Vnpm.SemVer.trim req.rawSpec
  return .arr #[.str kind, requestFields req, .str fetch, .str (req.asString none (some fetch)),
    either (purl req kind defaultRegistry), either (purl req kind "https://packages.example.test")]

end Tests.SpecProbe
