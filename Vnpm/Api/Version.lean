import Vnpm.Api.Protocol
import Vnpm.Lifecycle.Version
import Vnpm.Package.GitPlan
import Vnpm.SemVer.Coerce

namespace Vnpm.Api.Version

open Package

def strings (xs : List String) := Json.arr (xs.map Json.str)

def schedule (ignore : Bool) : List String :=
  Lifecycle.versionSchedule (fun e => [e]) (fun e => [e]) "save" "git" ignore

def ready (change : Bump.Change) (ignore : Bool) : Json :=
  .obj [("next",.str change.next),
    ("env",.obj ((Lifecycle.versionEnv change).map fun (k,v) => (k,.str v))),
    ("steps",strings (schedule ignore))]

/-- Keep the caller's original requested value in JS, including objects and
    symbols. A non-string, truthy preid only rejects prerelease increments. -/
def select (current : String) (req id : Option String) (allow ignore : Bool)
    (tag : Option String) : Json := Id.run do
  let some requested := req | return .null
  if requested.startsWith "pre" && id.isNone then return .null
  match Bump.decideVersion current requested (id.getD "") allow tag with
  | .selected change => return ready change ignore
  | .unchanged v => return .obj [("same",.str v)]
  | .invalid => return .null

def optional : Json → Except Error (Option String)
  | .null => .ok none
  | .str s => .ok (some s)
  | _ => .error invalid

def plan : Json → Result
  | .arr [value,req,id,.bool allow,.bool ignore,tag] => do
    let .ok current := Bump.currentVersion (.obj [("version",value)]) |
      throw {name := "TypeError", message := "version.trim is not a function"}
    return select current (← optional req) (← optional id) allow ignore (← optional tag)
  | _ => .error invalid

def coerce : Json → Result
  | .str tag => match SemVer.tagVersion tag with
    | some v => .ok (.str v)
    | none => .error {message := "Tag is not a valid version: " ++ Json.quote tag}
  | _ => .error invalid

def policy (force : Bool) : GitPlan.Options :=
  ⟨true,force,true,false,false,false,"",""⟩

def authorize (state : GitPlan.State) (force : Bool) : Result :=
  match GitPlan.check (policy force) state with
  | .error message => .error {message}
  | .ok p =>
    let warnings := if state == .missing then GitPlan.missingMessages
      else if p.warning.isEmpty then [] else [p.warning]
    .ok (.arr [.bool p.publishTag,strings warnings])

def permission : Json → Result
  | .arr [.str "clean",.bool force] => authorize .clean force
  | .arr [.str "dirty",.bool force] => authorize .dirty force
  | .arr [.str "missing",.bool force] => authorize .missing force
  | _ => .error invalid

def stepName : GitPlan.Step → String
  | .addManifest => "package.json"
  | .addLock => "package-lock.json"
  | .commit => "commit"
  | .tag => "tag"

def steps : Json → Result
  | .arr [.bool enabled,.bool locked] =>
    .ok (strings ((GitPlan.steps {publishTag := enabled} locked).map stepName))
  | _ => .error invalid

def inspect : Json → Result
  | .str "describe" => .ok (strings GitPlan.describe)
  | .str "status" => .ok (strings GitPlan.status)
  | .arr args =>
    if args.all (·.string?.isSome) then
      .ok (strings (GitPlan.invoke (args.filterMap Json.string?)))
    else .error invalid
  | _ => .error invalid

def command : Json → Result
  | .arr [.str "commit",.str v,.bool hooks,.bool same,.bool sign,.str message] =>
    let opts := {policy false with hooks, allowSame := same, signCommit := sign, message}
    .ok (strings (GitPlan.arguments opts "" v .commit))
  | .arr [.str "tag",.str v,.str tagPrefix,.bool same,.bool sign,.str message] =>
    let opts := {policy false with tagPrefix, allowSame := same, signTag := sign, message}
    .ok (strings (GitPlan.arguments opts "" v .tag))
  | _ => .error invalid

end Vnpm.Api.Version
