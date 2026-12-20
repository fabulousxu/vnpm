import Vnpm.CLI.Diagnostics
import Vnpm.CLI.Usage
import Vnpm.Package.Manifest
import Vnpm.Data.Utf16

namespace Vnpm.CLI.Suggest

/-- One Levenshtein row, carrying the previous diagonal cell across columns. -/
private def row (columns : List Nat) (above : List Nat) (unit : Nat) : List Nat := Id.run do
  let mut diagonal := above.headD 0
  let mut left := diagonal + 1
  let mut result := [left]
  for col in columns, up in above.tail do
    left := min (min left up + 1) (diagonal + if unit == col then 0 else 1)
    diagonal := up
    result := left :: result
  return result.reverse

def distance (a b : List Nat) : Nat :=
  let last := a.foldl (row b) (List.range (b.length + 1))
  last.getLast?.getD 0

structure Candidate where
  key : String
  command : String
  description : String
  deriving BEq, Repr

def candidates (raw : String) (pkg : Json) : List Candidate :=
  let commands := commandDocs.filterMap fun doc =>
    if doc.parent.isEmpty && doc.name != raw then
      some (⟨doc.name, doc.name, doc.description⟩ : Candidate) else none
  let scripts := (Package.scripts pkg).filterMap fun (name, _) =>
    if ["stop", "start", "test", "restart"].contains name then none
    else some (⟨name, "run " ++ name, s!"run the \"{name}\" package script"⟩ : Candidate)
  let bins := (Package.bins pkg).map fun (name, _) =>
    (⟨name, "exec " ++ name,
      s!"run the \"{name}\" command from either this or a remote npm package"⟩ : Candidate)
  commands ++ scripts ++ bins

def close (input : List Nat) (entry : Candidate) : Bool :=
  let key := Utf16.units entry.key
  let gap := max (input.length - key.length) (key.length - input.length)
  gap * 5 < input.length * 2 && distance input key * 5 < input.length * 2

def best (raw : String) (pkg : Json) : List Candidate :=
  let input := Utf16.units raw
  ((candidates raw pkg).filter (close input)).take 3

def hints (raw : String) (pkg : Json) : String :=
  let choices := best raw pkg
  if choices.isEmpty then "" else
    let question := if choices.length == 1 then "this" else "one of these"
    let lines := choices.map fun c => "  npm " ++ c.command ++ " # " ++ c.description
    "\n\nDid you mean " ++ question ++ "?\n" ++ String.intercalate "\n" lines

def unknownCommand (raw : String) (pkg : Json) (cfg : Config.Layers) : Result := Id.run do
  -- In npm, Object.keys(null) interrupts suggestion formatting before output.flush.
  if pkg.get? "scripts" == some .null then return { exitCode := 1, stderr := exitLog cfg }
  let output := String.intercalate "\n" [
    "Unknown command: \"" ++ raw ++ "\"", hints raw pkg,
    "To see a list of supported npm commands, run:", "  npm help", ""]
  return { exitCode := 1, stdout := output ++ if cfg.flag "json" then jsonError "EUNKNOWNCOMMAND" "" else "" }

end Vnpm.CLI.Suggest
