import Vnpm.Api.Protocol

namespace Vnpm.Api.ArbIdealEntry

/-- A cached result bypasses settings, clock and tracker creation. For
    fresh trees the host enters the tracking scope only after settings
    succeed and awaits the commands in order inside that scope. -/
inductive Step where
  | init | extensions | inflate | requests | build | flags | failures | finish
  deriving Repr, DecidableEq

def Step.name : Step → String
  | .init => "init"
  | .extensions => "extensions"
  | .inflate => "inflate"
  | .requests => "requests"
  | .build => "build"
  | .flags => "flags"
  | .failures => "failures"
  | .finish => "finish"

def steps (cached : Bool) : List Step :=
  if cached then [] else [.init,.extensions,.inflate,.requests,.build,.flags,.failures,.finish]

def schedule (cached : Bool) : Json :=
  match (steps cached).map Step.name with
  | [] => .null
  | commands => .obj [("tracker",.str "idealTree"),("commands",.arr (commands.map Json.str))]

def plan : Json → Result
  | .bool cached => .ok (schedule cached)
  | _ => .error invalid

end Vnpm.Api.ArbIdealEntry
