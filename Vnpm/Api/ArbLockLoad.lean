import Vnpm.Api.ArbLockMeta
import Vnpm.Lockfile.Serialize

namespace Vnpm.Api.ArbLockLoad
open ArbDecision Lockfile

def files (hidden : Bool) : List String :=
  let main := Options.filename {hidden}
  if hidden then [main] else [main,"yarn.lock"]

def initial : Tree String String :=
  .ask "hidden" (.leaf "default") (.ask "requested" (.leaf "parse") (.leaf "none"))

def version : Tree String String :=
  .ask "requested" (.leaf "request")
    (.ask "provided" (.ask "v1" (.leaf "default") (.leaf "input")) (.leaf "default"))

def ancient : Tree String Bool :=
  .ask "loaded" (.ask "modern" (.leaf false) (.ask "requires" (.leaf false) (.leaf true))) (.leaf false)

def legacy : Tree String Bool :=
  .ask "dependencies" (.ask "packages" (.leaf false) (.leaf true)) (.leaf false)

def accept : Tree String Bool :=
  .ask "any" (.ask "resolved" (.ask "integrity"
    (.ask "version" (.leaf true) (.leaf false)) (.leaf false)) (.leaf false)) (.leaf false)

def rules : Json := .obj [
  ("defaultVersion",.num defaultVersion), ("maxVersion",.num maxVersion),
  ("order",ArbLockMeta.strings keyOrder),
  ("files",.arr ([false,true].map fun hidden => ArbLockMeta.strings (files hidden))),
  ("initial",initial.encode id Json.str), ("version",version.encode id Json.str),
  ("ancient",ancient.encode id Json.bool), ("legacy",legacy.encode id Json.bool),
  ("accept",accept.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "future",.str input] =>
    let reason := tooNew (.str input)
    .error {code := reason.code, message := reason.message}
  | _ => .error invalid

end Vnpm.Api.ArbLockLoad
