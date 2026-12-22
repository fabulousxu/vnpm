import Vnpm.Api.Protocol

namespace Vnpm.Api.ConfigCredential

structure Presence where
  token : Bool
  username : Bool
  password : Bool
  cert : Bool
  key : Bool
  deriving Repr

inductive Action where
  | remove (key : String)
  | set (key field : String)
  | fail (message : String)
  deriving Repr, DecidableEq

open Action

def tls (p : Presence) := p.cert && p.key

def update (p : Presence) : List Action :=
  if p.token then [set "_authToken" "token",remove "_password",remove "username"]
  else if p.username && p.password then
    [remove "_authToken",set "username" "username",set "_password" "password"]
  else if p.username then [fail "must include password"]
  else if p.password then [fail "must include username"]
  else if tls p then []
  else [fail "No credentials to set."]

def changes (p : Presence) : List Action :=
  remove "always-auth" ::
    ((if tls p then [set "certfile" "certfile",set "keyfile" "keyfile"] else []) ++ update p)

def action : Action → Json
  | .remove key => .arr [.str "delete",.str key]
  | .set key field => .arr [.str "set",.str key,.str field]
  | .fail msg => .arr [.str "fail",.str msg]

def unscoped := ["-authtoken","_authToken","_authtoken","_auth","_password","username"]
def boundKeys := ["_authToken","_auth","_password","username","email","certfile","keyfile"]

def clear (shared : Bool) : List (Bool × String) :=
  (if shared then unscoped.map (false,·) else []) ++ boundKeys.map (true,·)

def alternatives : List (String × List String) :=
  [("token",["_authToken"]),("pair",["username","_password"]),("basic",["_auth"])]

def plan : Json → Result
  | .arr [.str "set",.bool token,.bool user,.bool password,.bool cert,.bool key] =>
    .ok <| .arr ((changes ⟨token,user,password,cert,key⟩).map action)
  | .arr [.str "clear",.bool same] =>
    .ok <| .arr ((clear same).map fun (bound,k) => Json.arr [.bool bound,.str k])
  | .arr [.str "read"] =>
    .ok <| .arr (alternatives.map fun (kind,keys) => Json.arr [.str kind,.arr (keys.map Json.str)])
  | _ => .error invalid

end Vnpm.Api.ConfigCredential
