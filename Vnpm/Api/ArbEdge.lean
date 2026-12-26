import Vnpm.Api.ArbDecision
import Vnpm.Graph.Overrides
import Vnpm.Package.Extensions

namespace Vnpm.Api.ArbEdge
open Graph ArbDecision

def kinds : List Kind := [.prod,.dev,.optional,.peer,.peerOptional,.workspace]

def flags (k : Kind) : Json := .obj [
  ("workspace",.bool (k == .workspace)), ("prod",.bool (k == .prod)), ("dev",.bool (k == .dev)),
  ("optional",.bool k.isOptional), ("peer",.bool k.isPeer)]

inductive Check where
  | sameName | attached | overridden | bundled | effective | original | excluded
  deriving DecidableEq, Repr

def Check.key : Check → String
  | .sameName => "sameName"
  | .attached => "attached"
  | .overridden => "overridden"
  | .bundled => "bundled"
  | .effective => "effective"
  | .original => "original"
  | .excluded => "excluded"

inductive ResultOfCheck where
  | pass | fail | raw | current
  deriving DecidableEq, Repr

def ResultOfCheck.json : ResultOfCheck → Json
  | .pass => .bool true
  | .fail => .bool false
  | .raw => .str "original"
  | .current => .str "effective"

/-- Direct validation results are returned as-is. Under selective
    overrides the second chance is raw minus the explicitly replaced set. -/
def satisfaction : Tree Check ResultOfCheck :=
  .ask .sameName
    (.ask .attached
      (.ask .overridden
        (.ask .bundled (.leaf .raw)
          (.ask .effective (.leaf .pass)
            (.ask .original (.ask .excluded (.leaf .fail) (.leaf .pass)) (.leaf .fail))))
        (.leaf .current))
      (.leaf .fail))
    (.leaf .fail)

def satisfied (read : Check → Bool) : Bool :=
  match satisfaction.run read with
  | .pass => true
  | .fail => false
  | .raw => read .original
  | .current => read .effective

inductive Status where
  | clear | ok | problem (value : Problem)
  deriving DecidableEq, Repr

def Status.json : Status → Json
  | .clear => .null
  | .ok => .str "OK"
  | .problem value => .str value.label

def Status.problem? : Status → Option Problem
  | .problem p => some p
  | _ => none

/-- A missing optional dependency is valid but must be rechecked.
    Only a present and accepted dependency can cache a successful check. -/
def diagnosis : Tree String Status :=
  .ask "present"
    (.ask "localPeer" (.leaf (.problem .peerLocal))
      (.ask "valid"
        (.ask "conflict" (.leaf (.problem .invalid)) (.leaf .ok))
        (.leaf (.problem .invalid))))
    (.ask "optional" (.leaf .clear) (.leaf (.problem .missing)))

def reload : Tree String String :=
  .ask "changed" (.leaf "move")
    (.ask "hard" (.leaf "reset")
      (.ask "propagate" (.leaf "propagate") (.leaf "keep")))

def constructor : Tree String String :=
  .ask "spec"
    (.ask "type"
      (.ask "workspace"
        (.ask "name"
          (.ask "from"
            (.ask "accept" (.leaf "") (.leaf "accept field must be a string if provided"))
            (.leaf "must provide \"from\" node"))
          (.leaf "must provide dependency name"))
        (.leaf "workspace edges must be a symlink"))
      (.leaf "invalid type"))
    (.leaf "must provide string spec")

def strings (xs : List String) := Json.arr (xs.map Json.str)

/-- Each guard is a distinct read. A getter can return a different value
    between the first probe, wildcard check and prefix inspection. -/
def spec : Tree String String :=
  requireAll ["present", "concrete", "sameName"]
    (.ask "dollar" (.leaf "reference") (.leaf "literal")) (.leaf "raw")

/-- Read the first truthy field a second time to return its value. If that
    read turns falsy the caller falls back to the next package, not field. -/
def probe (fields : List String) : Tree String (Option String) :=
  fields.foldr (fun k next => .ask k (.leaf (some k)) next) (.leaf none)

/-- The virtual root replaces the normal root. The local manifest is only
    consulted when the selected root has no usable binding. -/
def binding : Tree String (Option String) :=
  let fallback := Tree.ask "local" (.leaf (some "local")) (.leaf none)
  .ask "virtual"
    (.ask "source" (.leaf (some "source")) fallback)
    (.ask "root" (.leaf (some "root")) fallback)

def label : Option String → Json
  | some k => .str k
  | none => .null

def rules : Json := .obj [
  ("types",strings (kinds.map Kind.label)),
  ("errors",strings ("DETACHED" :: [Problem.missing,.peerLocal,.invalid].map Problem.label)),
  ("kinds",.obj (kinds.map fun k => (k.label, flags k))),
  ("check",satisfaction.encode Check.key ResultOfCheck.json),
  ("error",diagnosis.encode id Status.json), ("reload",reload.encode id Json.str),
  ("init",constructor.encode id Json.str),
  ("spec",spec.encode id Json.str), ("binding",binding.encode id label),
  ("probe",(probe Overrides.referenceFields).encode id label),
  ("references",strings Overrides.referenceFields),
  ("repairs",strings Package.Extensions.fields)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbEdge
