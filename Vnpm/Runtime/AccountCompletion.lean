import Vnpm.Commands.Completion
import Vnpm.Commands.Unpublish
import Vnpm.Commands.Access
import Vnpm.Commands.Owner

namespace Vnpm.Runtime.AccountCompletion

open Config CLI RegistryAPI

/-- Only read command options that are applicable to these queries.
    Partial shell input cannot opt an offline session into network access. -/
def options (loaded : Loaded) (cursor : Completion.Cursor) : Layers :=
  let cfg := loaded.config
  let parsed := (cursor.prior.foldlM Argv.step {}).toOption
  let opts := (parsed.map (·.finish.options)).getD []
  let allowed := ["global","location","scope","registry","prefer-offline","prefer-online","tag","otp"]
  let pairs := opts.filter fun (k,v) => allowed.contains k || (k == "offline" && v == .flag true)
  let (layer,_) := Validation.clean loaded.ctx .cli {bindings := pairs}
  let cli := cfg.atSource .cli
  cfg.set .cli {cli with bindings := layer.bindings ++ cli.bindings}

def owners (loaded : Loaded) : RegistryAPI.Run (List String) := do
  let some name ← OwnerCommand.localName loaded | return []
  let p ← spec loaded name
  unless p.registry do return []
  let cl ← start loaded "completion"
  let .ok data ← cl.packument p.request | return []
  log data.notice
  let rows := (data.data.get "maintainers").items
  if rows.any (· == .null) then return []
  return rows.map (·.text "name")

def expand {m : Type → Type} [Monad m] (items : List String) (versions : String → m (List String)) :
    m (List String) := do
  let [name] := items | return items
  if !Package.Name.validOld name then return []
  let replies ← versions name
  if replies.isEmpty then return [name]
  return replies.map (name ++ "@" ++ ·)

def packages (loaded : Loaded) (fragment : String) : RegistryAPI.Run (List String) := do
  let cl ← start loaded "completion"
  let name ← username cl
  if name.isEmpty then return []
  let rows ← AccessCommand.packages cl name
  let keys := (Package.Update.entries rows).map Prod.fst
  if fragment.isEmpty || keys.isEmpty then return keys
  let p ← spec loaded fragment
  let matching := keys.filter (·.startsWith (p.request.name.getD "undefined"))
  expand matching fun pkg => do
    let target ← spec loaded pkg
    UnpublishCommand.versions cl target.request

/-- npm completion treats failed dynamic providers as no suggestions.
    Keep notices that have already been emitted by a successful read. -/
def provide (loaded : Loaded) (cursor : Completion.Cursor) (isOwner : Bool) : IO Result :=
  RegistryAPI.run do
    let loaded := {loaded with config := options loaded cursor}
    try
      let values ← if isOwner then owners loaded else packages loaded cursor.fragment
      let result := Completion.output cursor.fragment values
      return {result with stdout := redact result.stdout}
    catch _ => return {}

end Vnpm.Runtime.AccountCompletion
