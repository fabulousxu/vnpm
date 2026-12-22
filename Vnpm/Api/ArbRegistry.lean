import Vnpm.Api.Protocol
import Vnpm.Install.RegistrySource

namespace Vnpm.Api.ArbRegistry
open Install.RegistrySource Registry.Address

/-- The host URL parser supplies canonical fields. Neither credentials
    nor query parameters need to cross the API boundary. -/
structure Location where
  url : URL
  userinfo : Bool
  deriving Repr

def decode : Json → Except Error Location
  | .arr [.str scheme,.str host,.str path,.bool userinfo] =>
    .ok ⟨⟨scheme,host,path,""⟩,userinfo⟩
  | _ => .error invalid

def eligible (where_ : Location) : Bool :=
  !where_.userinfo && (where_.url.scheme == "http" || where_.url.scheme == "https") &&
    !where_.url.host.isEmpty && where_.url.path.startsWith "/"

def allowed (effective : Location) (registries : List Location) : Bool :=
  eligible effective && registries.all eligible &&
    mediated (registries.map (·.url)) effective.url

def preserve (kind : String) : Bool :=
  ["file","directory","git"].contains kind

def replacement (input registry : Location) (rule : String) (source : Option URL) : Json :=
  match rewrite? input.url registry.url rule source with
  | none => .bool false
  | some target =>
    if input.userinfo && !sameOrigin input.url target then .null else .str target.path

def scopedKey (name : String) : String :=
  (if name.startsWith "@" then name else "@" ++ name) ++ ":registry"

def plan : Json → Result
  | .arr [.str "source",.str kind] => .ok (.bool (preserve kind))
  | .arr [.str "key",.str name] => .ok (.str (scopedKey name))
  | .arr [.str "rewrite",u,r,.str rule,source] => do
    let parsed ← if source == .null then pure none else some <$> decode source
    return replacement (← decode u) (← decode r) rule (parsed.map (·.url))
  | .arr [.str "allowed",u,.arr candidates] => do
    return .bool (allowed (← decode u) (← candidates.mapM decode))
  | _ => .error invalid

end Vnpm.Api.ArbRegistry
