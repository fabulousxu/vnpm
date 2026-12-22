import Vnpm.Api.Protocol
import Vnpm.Exec.Command
import Vnpm.Exec.Interaction

namespace Vnpm.Api.ExecRun

open Exec

inductive Change where
  | keep | shift | replace | encoded
  deriving DecidableEq, Repr

structure Plan where
  script : Option String
  args : List String
  change : Change
  interactive : Bool
  deriving Repr

/-- For an omitted shell, the default chooses a quoting convention only.
    An empty invocation still forwards the original (possibly absent)
    scriptShell. PowerShell encodes all arguments into a new command,
    whereas POSIX and cmd mutate the caller's array. -/
def prepare (explicit : Option String) (fallback call : String) (args : List String) :
    Except Package.Spec.Error Plan := do
  let shell := (explicit.filter (!·.isEmpty)).getD fallback
  let command ← invocation shell call args
  let empty := call.isEmpty && args.isEmpty
  let script := if empty then explicit else some command.script
  let change := if !call.isEmpty then Change.keep
    else if args.isEmpty then .shift
    else if ["powershell","pwsh"].contains (shellBase shell) then .encoded
    else .replace
  return ⟨script,command.args,change,script == explicit⟩

def encode (p : Plan) : Json :=
  let tag := match p.change with
    | .keep => "keep"
    | .shift => "shift"
    | .replace => "replace"
    | .encoded => "encoded"
  .arr [(p.script.map Json.str).getD .null,.arr (p.args.map Json.str),.str tag,.bool p.interactive]

def plan : Json → Result
  | .arr [raw,.str fallback,.str cmd,.arr argv] => do
    let explicit ← match raw with
      | .null => pure none
      | .str shell => pure (some shell)
      | _ => throw invalid
    let some args := argv.mapM Json.string? | throw invalid
    let job ← (prepare explicit fallback cmd args).mapError fun e =>
      {message := e.message, code := e.code}
    return encode job
  | _ => .error invalid

/-- The only environment values needed for CI detection are the CI
    override and the Node path. For the other keys use presence bits. -/
def context (keys : List String) (off : Bool) (node : String) : Config.Environment :=
  (if off then [("CI","false")] else []) ++ [("NODE",node)] ++ keys.map (·,"1")

def platform : Json → Result
  | .arr [.arr raw,.bool off,.str node] => do
    let some keys := raw.mapM Json.string? | throw invalid
    return .bool (ci (context keys off node))
  | _ => .error invalid

def prompt : Json → Result
  | .arr [.bool interactive,.bool tty,.bool server] => .ok <|
    match selectMode interactive tty server with
    | .disabled => .arr [.str disabledMessage]
    | .introduce => .arr [.str greeting,.str goodbye]
    | .run => .arr []
  | _ => .error invalid

end Vnpm.Api.ExecRun
