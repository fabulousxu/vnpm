import Vnpm.Data.Cidr
import Vnpm.Registry.Token

namespace Vnpm.Registry.Token.Create

open Config

def fields := ["name","token-description","password","packages","packages-all","scopes","orgs",
  "packages-and-scopes-permission","orgs-permission","expires","cidr","bypass-2fa"]

def authorized (cfg : Layers) : Bool :=
  fields.all (fun k => cfg.values k == (cfg.set .project {}).values k)

def grantsPublish (cfg : Layers) : Bool :=
  cfg.string "packages-and-scopes-permission" == "read-write"

def warning :=
  "Creating a token that can publish directly to the registry. " ++
  "Consider `--packages-and-scopes-permission=read-write-stage-only` " ++
  "instead — with a stage-only token, your releases go to a staging " ++
  "queue for you to approve before they go public. Bypass-2FA tokens " ++
  "with direct-publish access will stop working in January 2027. " ++
  "See https://gh.io/bypass-2fa-tokens-no-longer-publish."

def values (cfg : Layers) (key : String) : List String :=
  (cfg.values key).filterMap fun v => if v == .null then none else some v.render

def expiry (cfg : Layers) : Option Json := do
  match cfg.get "expires" with
  | some (.number n) =>
    guard (n.mantissa != 0)
    let digits := toString n.mantissa.natAbs
    let whole := if digits.length > n.exponent + 21 || n.exponent ≥ digits.length + 6 then
        (digits.take 1).toString
      else (digits.take (digits.length - n.exponent)).toString
    let value := (whole.toNat?).getD 0
    return .num ⟨if n.mantissa < 0 then -(Int.ofNat value) else Int.ofNat value,0⟩
  | some .infinity | some .negativeInfinity => return .null
  | _ => none

def optional (cfg : Layers) (key field : String) : Json.Fields :=
  let s := cfg.string key
  if s.isEmpty then [] else [(field,.str s)]

def group (key : String) (items : List String) : Json.Fields :=
  if items.isEmpty then [] else [(key,.arr (items.map Json.str))]

def enabled (cfg : Layers) (key field : String) : Json.Fields :=
  if cfg.flag key then [(field,.bool true)] else []

def permissions (cfg : Layers) : Json.Fields :=
  optional cfg "packages-and-scopes-permission" "packages_and_scopes_permission" ++
  optional cfg "orgs-permission" "orgs_permission"

def body (cfg : Layers) (password : String) (cidrs : List String) : Json :=
  let name := match cfg.get "name" with | some (.text s) => Json.str s | _ => .null
  .obj ([("name",name), ("password",Json.str password)] ++
    optional cfg "token-description" "description" ++ group "packages" (values cfg "packages") ++
    enabled cfg "packages-all" "packages_all" ++ group "scopes" (values cfg "scopes") ++
    group "orgs" (values cfg "orgs") ++ permissions cfg ++
    (expiry cfg).toList.map ("expires",·) ++ group "cidr_whitelist" cidrs ++
    enabled cfg "bypass-2fa" "bypass_2fa")

def request {m : Type → Type} [Monad m] (cfg : Layers) (cidrs : List String)
    (ask : Unit → m String) (send : String → Json → m Json) : m (Option Json) := do
  if cfg.flag "dry-run" || cfg.flag "offline" || !authorized cfg then return none
  let saved := cfg.string "password"
  let password ← if saved.isEmpty then ask () else pure saved
  if password.isEmpty then return none
  return some (← send password (body cfg password cidrs))

def visible (reply : Json) : Json :=
  match reply with
  | .obj rows => .obj (rows.filter fun (k,_) => !["key","updated","password"].contains k)
  | data => data

end Vnpm.Registry.Token.Create
