import Vnpm.Api.Protocol
import Vnpm.Runtime.Retirement
import Vnpm.Lockfile.Spec

namespace Vnpm.Api.ArbPaths
open Lockfile.Legacy

def retire (dir base hash : String) :=
  Config.Path.absolute dir (Runtime.Retirement.leaf base hash)

def registryName (base : String) (pathname : Option String) : Option String := do
  let raw ← pathname
  let parts := (raw.drop 1).toString.splitOn "/-/"
  guard (parts.getLast? == some base)
  parts.dropLast.getLast?

def fromName (base name : String) : Json :=
  match fromBase base name with
  | some (n,v) => .obj [("name",.str n),("version",.str v)]
  | none => .null

def fallback (base : String) : Json → Result
  | .str n => .ok (fromName base n)
  | .null => .error {name := "TypeError",message := "Cannot read properties of null (reading 'split')"}
  | .bool false => .error {name := "TypeError",message := "Cannot read properties of undefined (reading 'split')"}
  | .bool true => .error {name := "TypeError",message := "name.split is not a function"}
  | _ => .error invalid

def version (name : Json) (base : String) (pathname : Option String) : Result :=
  if !base.endsWith ".tgz" then .ok .null
  else match registryName base pathname with
    | some before => .ok (fromName base before)
    | none => fallback base name

def plan : Json → Result
  | .arr [.str "relative",.str base,.str target] => .ok (.str (relative base target))
  | .arr [.str "portable",.str path] => .ok (.str (portable path))
  | .arr [.str "version",name,.str base,.null] => version name base none
  | .arr [.str "version",name,.str base,.str pathname] => version name base (some pathname)
  | _ => .error invalid

end Vnpm.Api.ArbPaths
