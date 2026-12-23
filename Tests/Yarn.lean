import Lean.Data.Json
import Vnpm.Lockfile.Yarn
import Vnpm.Integrity.Recorded

namespace Tests.Yarn

open Vnpm Vnpm.Lockfile.Yarn

def probe (s : String) : Lean.Json := Id.run do
  let .ok d := Json.parse s | return .null
  let t := parse (d.text "text")
  let failure := t.error.map fun err =>
    Lean.Json.arr #[Lean.toJson err.position, Lean.toJson err.line, .str err.content]
  let lookups := ((d.get "specs").items.filterMap Json.string?).map fun raw => Id.run do
    let ctx := (⟨"/fixture", "/home/u"⟩ : Package.Spec.Context)
    let .ok spec := Package.Spec.parse ctx raw | return Lean.Json.null
    match check ctx t (d.get "locked" == .bool true) spec with
    | .error e => return Lean.toJson [e.code, e.message]
    | .ok none => return .arr #[.str raw, .null, .null]
    | .ok (some hint) => return .arr #[.str hint.spec.request.raw, .str hint.resolved, Lean.toJson hint.integrity]
  let entries := Lean.Json.mkObj (t.index.toList.map fun (key, _) =>
    (key, (Lean.Json.parse ((t.lookup key).getD .null).render).toOption.getD .null))
  return .arr #[Lean.toJson failure, .str t.render, entries, .arr lookups.toArray]

def run : IO Unit := do
  let table := parse "a@1, a@^1:\n  version \"1.1.0\"\n  resolved \"https://registry.yarnpkg.com/a/-/a-1.1.0.tgz#old\""
  let ctx := (⟨"/app", "/home"⟩ : Package.Spec.Context)
  let .ok spec := Package.Spec.parse ctx "a@1" | throw (IO.userError "invalid spec")
  let .ok (some hint) := check ctx table false spec | throw (IO.userError "missing yarn pin")
  unless hint.spec.request.raw == "a@1.1.0" && hint.resolved == "https://registry.npmjs.org/a/-/a-1.1.0.tgz" do
    throw (IO.userError "incorrect yarn resolution")
  let .ok none := check ctx table true spec | throw (IO.userError "yarn overrode npm lock")
  let some e := (parse "\nasdf@foo:\n  this !is not vlid\n").error | throw (IO.userError "accepted invalid yarn")
  unless e.line == 3 && e.position == 11 do throw (IO.userError "incorrect error location")
  let partialTable := parse "#😀\r\na@1, a@2:\r\n  version 1\r\nlost\r  bad\r\n  version 2"
  let some issue := partialTable.error | throw (IO.userError "accepted partial entry")
  unless issue.line == 4 && issue.position == Utf16.length "#😀\r\na@1, a@2:\r\n  version 1\r\nlost\r" &&
      issue.content == "  bad\r\n" &&
      (partialTable.lookup "a@1").map (·.text "version") == some "1" &&
      partialTable.lookup "a@1" == partialTable.lookup "a@2" do
    throw (IO.userError "Yarn partial entry or invalid offset")
  let singleColon := parse ":\n"
  unless singleColon.error.isSome && singleColon.groups.isEmpty do
    throw (IO.userError "Yarn empty key")
  let repeated := parse "x@1, x@2:\n  version 1\nx@2:\n  version 2\n"
  unless (repeated.lookup "x@1").map (·.text "version") == some "1" &&
      (repeated.lookup "x@2").map (·.text "version") == some "2" do
    throw (IO.userError "Yarn last version per key")
  let hashes := Integrity.parse "sha1-YQ== sha512-Yg=="
  let mismatch := Integrity.parse "sha1-YQ== sha512-Yw=="
  if Integrity.equivalent hashes mismatch then throw (IO.userError "accepted only the weaker digest")
  let .error problem := Integrity.combine hashes mismatch | throw (IO.userError "replaced existing digest")
  unless problem.code == "EINTEGRITY" do throw (IO.userError "wrong digest failure")
  let .ok more := Integrity.combine hashes (Integrity.parse "sha512-Yg== sha256-Yw==") |
    throw (IO.userError "rejected additional algorithm")
  unless Integrity.render more == "sha1-YQ== sha512-Yg== sha256-Yw==" do
    throw (IO.userError "duplicated digest during extension")
  IO.println "Yarn registry pin, npm precedence and parse diagnostics passed."

end Tests.Yarn
