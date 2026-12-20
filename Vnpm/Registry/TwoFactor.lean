import Vnpm.Registry.Profile
import Vnpm.Registry.Login
import Vnpm.Registry.Token
import Vnpm.Data.Form

namespace Vnpm.Registry.TwoFactor

open Config Package.Update

inductive Mode where
  | authOnly
  | writes
  deriving BEq, Repr

def Mode.text : Mode → String
  | .authOnly => "auth-only"
  | .writes => "auth-and-writes"

def parse (args : List String) (json tab : Bool) : Except String Mode := do
  let mode ← match args with
    | [] | [""] | ["auth-and-writes"] => pure Mode.writes
    | ["auth-only"] => pure Mode.authOnly
    | [other] => throw ("Invalid two-factor authentication mode \"" ++ redact other ++ "\".\n" ++
        "Valid modes are:\n" ++
        "  auth-only - Require two-factor authentication only when logging in\n" ++
        "  auth-and-writes - Require two-factor authentication when logging in AND when publishing")
    | _ => throw "npm profile enable-2fa [auth-and-writes|auth-only]"
  if json || tab then
    throw ("Enabling two-factor authentication is an interactive operation and " ++
      (if json then "JSON" else "parseable") ++ " output mode is not available")
  return mode

inductive Plan where
  | disabled
  | unchanged (mode : Mode)
  | remove
  | enable (mode : Mode) (reset : Bool)
  deriving BEq, Repr

def plan (desired : Option Mode) (doc : Json) : Plan :=
  let current := doc.get "tfa"
  let pending := truthy (current.get "pending")
  match desired with
  | none => if !truthy current || pending then .disabled else .remove
  | some mode => if !pending && current.text "mode" == mode.text then .unchanged mode
                 else .enable mode pending

def turnOff (password : String) : Json :=
  .obj [("tfa",.obj [("password",.str password),("mode",.str "disable")])]

def configure (password : String) (mode : Mode) : Json :=
  .obj [("tfa",.obj [("mode",.str mode.text),("password",.str password)])]

def finalize (code : String) : Json := .obj [("tfa",.arr [.str code])]

def exchange (password : String) : Json :=
  .obj [("password",.str password),("readonly",.bool false),("cidr_whitelist",.arr [])]

def write {m : Type → Type} [Monad m] (mode : Mode) (reset : Bool) (password : String)
    (submit : Json → Bool → m Json) : m Json := do
  if reset then discard (submit (turnOff password) false)
  submit (configure password mode) true

def apply {m : Type → Type} [Monad m] (dry offline : Bool) (intent : Option Mode)
    (get : Unit → m Json) (step : Plan → m Unit) : m Unit := do
  if dry || offline then return
  step (plan intent (← get ()))

/-- npm updates the default account, regardless of --scope. Only migrate
    an unambiguous Basic credential that the project did not select.
    Both requests must authenticate with exactly that same credential. -/
def migration (cfg : Layers) (base name password : String) : Option Login.Target := do
  let cli := cfg.atSource .cli
  let clean := cfg.set .cli {cli with bindings := ("scope",.text "") :: cli.bindings}
  let t ← Login.target clean
  guard (t.base == base && t.scope.isEmpty && !name.isEmpty && !password.isEmpty)
  let .basic account secret := (Account.profile (cfg.set .project {}) base).method | none
  guard (name == account && password == secret)
  let auth := "Basic " ++ Binary.base64 (name ++ ":" ++ password).toUTF8
  let data := (t.key,auth)
  let start ← Address.parse (Http.joinUrl base Profile.endpoint)
  let token ← Address.parse (Http.joinUrl base Token.endpoint)
  guard (Credentials.select cfg (Credentials.candidates cfg start) == some data &&
    Credentials.select cfg (Credentials.candidates cfg token) == some data)
  return t

def accountSelected (cfg : Layers) (base : String) : Bool :=
  (Address.parse (Http.joinUrl base Profile.endpoint)).any fun url =>
    let active := fun c => Credentials.select c (Credentials.candidates c url)
    active cfg == active (cfg.set .project {})

def printable := Oidc.usable

/-- Enrollment URLs are displayed as a byte-mode QR, never fetched. Require
    a single nonempty secret, a lossless spelling and no userinfo. -/
def secret (raw : String) : Option String := do
  guard (raw.startsWith "otpauth://" && printable raw)
  let noFragment := (raw.splitOn "#").headD ""
  let location :: rest := noFragment.splitOn "?" | none
  let host := ((location.drop 10).toString.splitOn "/").headD ""
  guard (!host.isEmpty && !host.contains '@' && !location.contains '\\')
  let args := String.intercalate "?" rest
  guard ((args.splitOn "&").length ≤ 1000)
  let [(_,key)] := (Form.parse args).filter (·.1 == "secret") | none
  guard (printable key)
  return key

def codes (reply : Json) (sensitive : List String) : Option (List String) := do
  let .arr data := reply.get "tfa" | none
  guard (!data.isEmpty)
  data.mapM fun v => do
    let s ← v.string?
    guard (printable s && !sensitive.contains s)
    return s

end Vnpm.Registry.TwoFactor
