import Vnpm.Api.Protocol
import Vnpm.Package.Dependencies

namespace Vnpm.Api.ConfigSelection

open Package.Dependencies

inductive Toggle where
  | dev | prod | optional | peer
  deriving DecidableEq, Repr

def tag : SaveType → String
  | .dev => "dev"
  | .prod => "prod"
  | .peer => "peer"
  | .optional => "optional"
  | .peerOptional => "peerOptional"

def target : Toggle → SaveType
  | .dev => .dev
  | .prod => .prod
  | .peer => .peer
  | .optional => .optional

def partner : Toggle → Option SaveType
  | .peer => some .optional
  | .optional => some .peer
  | _ => none

inductive Edit where
  | keep | clear | write (value : SaveType)
  deriving DecidableEq, Repr

def change (op : Toggle) (enabled : Bool) (old : Option SaveType) : Edit :=
  let kind := target op
  match enabled,partner op with
  | true,none => .write kind
  | false,none => if old == some kind then .clear else .keep
  | true,some other =>
    if old == some .peerOptional then .keep
    else if old == some other then .write .peerOptional else .write kind
  | false,some other =>
    if old == some kind then .clear
    else if old == some .peerOptional then .write other else .keep

def encode : Edit → Json
  | .keep => .null
  | .clear => .bool false
  | .write kind => .str (tag kind)

/-- Each listed test is a fresh JS getter access. The fallback requires
    no read, in particular for enabling dev or prod. -/
def tests (op : Toggle) (enabled : Bool) : List SaveType :=
  match enabled,partner op with
  | true,none => []
  | false,none => [target op]
  | true,some other => [.peerOptional,other]
  | false,some _ => [target op,.peerOptional]

def decisions (op : Toggle) (enabled : Bool) : List (SaveType × Edit) :=
  (tests op enabled).map (fun kind => (kind,change op enabled (some kind)))

def program (op : Toggle) (enabled : Bool) : Json :=
  let pairs := (decisions op enabled).map (fun (kind,edit) => Json.arr [.str (tag kind),encode edit])
  .arr [.arr pairs,encode (change op enabled none)]

inductive Side where
  | includeType | omitType
  deriving Repr, DecidableEq

inductive Check where
  | prod | dev | truthy | yes | no
  deriving Repr, DecidableEq

structure Condition where
  key : String
  check : Check
  side : Side
  deriving Repr, DecidableEq

/-- The first matching condition of each group appends a single value.
    Keep independent "also" and "dev" groups because aliases to the old
    array can observe both pushes, before unique values are selected. -/
def groups : List (String × List Condition) := [
  ("dev",[⟨"only",.prod,.omitType⟩,⟨"production",.truthy,.omitType⟩,⟨"production",.no,.includeType⟩]),
  ("dev",[⟨"also",.dev,.includeType⟩]),
  ("dev",[⟨"dev",.truthy,.includeType⟩]),
  ("optional",[⟨"optional",.no,.omitType⟩,⟨"optional",.yes,.includeType⟩])]

def condition (c : Condition) : Json :=
  let kind := match c.check with
    | .prod => "prod"
    | .dev => "dev"
    | .truthy => "truthy"
    | .yes => "yes"
    | .no => "no"
  .arr [.str c.key,.str kind,.bool (c.side == .includeType)]

def triggers := ["also","dev","include","only","optional","production"]

def options : Json :=
  let save := ([Toggle.dev,.optional,.peer,.prod]).map fun op =>
    ("save-" ++ tag (target op),Json.arr [program op false,program op true])
  let filters := groups.map fun (name,cs) => Json.arr [.str name,.arr (cs.map condition)]
  .obj [("save",.obj save),("filters",.arr filters),("triggers",.arr (triggers.map Json.str)),
    ("strategy",.obj [("global-style",.str "shallow"),("legacy-bundling",.str "nested")])]

def plan : Json → Result
  | .null => .ok options
  | _ => .error invalid

end Vnpm.Api.ConfigSelection
