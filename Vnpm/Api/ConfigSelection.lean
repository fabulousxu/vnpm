import Vnpm.Config.DependencyRules
import Vnpm.Api.Protocol
import Vnpm.Package.Dependencies

namespace Vnpm.Api.ConfigSelection

open Package.Dependencies Config.DependencyRules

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

def condition (c : Condition) : Json :=
  let kind := match c.check with
    | .prod => "prod"
    | .dev => "dev"
    | .truthy => "truthy"
    | .yes => "yes"
    | .no => "no"
  .arr [.str c.key,.str kind,.bool (c.side == .includeType)]

/-- The host keeps the original objects. Each guard reads its property
    once and the chosen actions execute in order, including getter calls
    made after a setter or after delegating to another definition. -/
inductive Object where
  | input | flat
  deriving DecidableEq, Repr

def Object.key : Object → String
  | .input => "input"
  | .flat => "flat"

inductive Guard where
  | always
  | truthy (side : Object) (key : Option String)
  | equal (side : Object) (key text : String)
  deriving DecidableEq, Repr

def Guard.encode : Guard → Json
  | .always => .null
  | .truthy side key => .arr [.str side.key, (key.map Json.str).getD .null, .null]
  | .equal side key value => .arr [.str side.key, .str key, .str value]

inductive Operand where
  | read (side : Object) (key : String) (negate : Bool := false)
  | observed
  | yes
  | text (value : String)
  deriving DecidableEq, Repr

def Operand.encode : Operand → Json
  | .read side key negate => .arr [.str side.key, .str key, .bool negate]
  | .observed => .null
  | .yes => .bool true
  | .text value => .str value

inductive Action where
  | set (side : Object) (key : String) (value : Operand)
  | copy (key : Option String)
  | delegate (key : String)
  deriving DecidableEq, Repr

def Action.encode : Action → Json
  | .set side key value => .arr [.str side.key, .str key, value.encode]
  | .copy key => .arr [.str "copy", (key.map Json.str).getD .null]
  | .delegate key => .arr [.str "delegate", .str key]

structure Rule where
  check : Guard
  yes : List Action
  no : List Action := []
  deriving DecidableEq, Repr

def Rule.encode (r : Rule) : Json :=
  .arr [r.check.encode, .arr (r.yes.map Action.encode), .arr (r.no.map Action.encode)]

def always (a : Action) : Rule := ⟨.always, [a], []⟩

def strategy := [("global-style", "shallow"), ("legacy-bundling", "nested")]

def strategyRules (mode : String) : List Rule :=
  [⟨.truthy .input none,
    [.set .input "install-strategy" (.text mode), .set .flat "installStrategy" (.text mode)], []⟩]

def lockRules : List Rule :=
  [always (.copy none),
   ⟨.truthy .flat (some "packageLockOnly"), [.set .flat "packageLock" .yes], []⟩]

def globalRules : List Rule :=
  [always (.copy none),
   ⟨.truthy .flat (some "global"), [.set .flat "location" (.text "global")], []⟩]

def rules : List (String × List Rule) :=
  (triggers.map fun name => (name, [always (.delegate "omit")])) ++
  (strategy.map fun (name, mode) => (name, strategyRules mode)) ++
  [("save-bundle", [⟨.truthy .input (some "save-bundle"),
     [.set .flat "saveBundle" (.read .input "save-peer" true)],
     [.set .flat "saveBundle" .observed]⟩]),
   ("save-exact", [always (.delegate "save-prefix")]),
   ("save-prefix", [⟨.truthy .input (some "save-exact"),
     [.set .flat "savePrefix" (.text "")],
     [.set .flat "savePrefix" (.read .input "save-prefix")]⟩,
     always (.set .input "save-prefix" (.read .flat "savePrefix"))]),
   ("ignore-scripts", [always (.set .flat "ignoreScripts" (.read .input "ignore-scripts")),
     ⟨.truthy .input (some "ignore-scripts"), [.set .flat "ignoreExtension" .yes], []⟩]),
   ("otp", [always (.copy none), ⟨.truthy .input (some "otp"),
     [.set .input "auth-type" (.text "legacy"), .copy (some "auth-type")], []⟩]),
   ("global", globalRules),
   ("location", globalRules ++ [⟨.equal .input "location" "global", [.set .flat "global" .yes], []⟩]),
   ("package-lock", lockRules), ("package-lock-only", lockRules)]

def effects : Json := .obj (rules.map fun (name, blocks) => (name, .arr (blocks.map Rule.encode)))

def options : Json :=
  let save := ([Toggle.dev,.optional,.peer,.prod]).map fun op =>
    ("save-" ++ tag (target op),Json.arr [program op false,program op true])
  let filters := groups.map fun (name,cs) => Json.arr [.str name,.arr (cs.map condition)]
  .obj [("save",.obj save),("filters",.arr filters),("triggers",.arr (triggers.map Json.str)),
    ("strategy",.obj (strategy.map fun (k,v) => (k,.str v))), ("effects",effects)]

def plan : Json → Result
  | .null => .ok options
  | _ => .error invalid

end Vnpm.Api.ConfigSelection
