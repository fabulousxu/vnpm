import Vnpm.Resolver.Progress

namespace Vnpm.Arborist.Timers

open Resolver.Progress

def label : Span → String
  | .init => "idealTree:init"
  | .actual => "arborist:ctor"
  | .requests => "idealTree:userRequests"
  | .inflate => "idealTree:inflate"
  | .metadata loc => "idealTree:inflate:" ++ loc
  | .build => "idealTree:buildDeps"
  | .node loc => "idealTree:" ++ (if loc.isEmpty then "#root" else loc)
  | .flags => "idealTree:fixDepFlags"

/-- Active timers in insertion order. A closed name can be used again. -/
abbrev Active := List (String × Nat)

def start (active : Active) (key : String) (now : Nat) : Except String Active :=
  if (active.lookup key).isSome then .error ("conflicting timer! " ++ key)
  else .ok (active ++ [(key,now)])

def stop (active : Active) (key : String) (now : Nat) : Except String (Nat × Active) := do
  let some opened := active.lookup key | throw ("timer not started! " ++ key)
  if now < opened then throw ("clock moved backwards! " ++ key)
  return (now - opened, active.filter (·.1 != key))

end Vnpm.Arborist.Timers
