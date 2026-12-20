import Vnpm.Registry.Login

namespace Vnpm.Registry.WebAuth

open Address Http

def endpoint := "/-/v1/login"

def fallback (status : Nat) : Bool := 400 ≤ status && status ≤ 500

/-- A proxy may forward npm's canonical registry name. Restore the selected
    origin and prefix just once and leave the polling query untouched. -/
def rewrite (base done : URL) : URL :=
  if Proxy.hostname done != "registry.npmjs.org" then done else
    let dir := (base.path.dropSuffix "/").toString
    let path := if dir.isEmpty || dir == "/" || done.path == dir || done.path.startsWith (dir ++ "/")
      then done.path else dir ++ done.path
    {base with path, query := done.query}

structure Dialog where
  login : String
  poll : URL

def dialog (base : URL) (login done : String) : Option Dialog := do
  let page ← Address.parse login
  let remote ← Address.parse done
  let dest := rewrite base remote
  guard (Oidc.secure page && Oidc.secure dest && Submit.under base dest)
  guard (!dest.path.contains '%' && !done.contains '#')
  return ⟨login,dest⟩

def waitMs (retry : String) : Nat :=
  let parts := retry.trimAscii.toString.splitOn "."
  let ms := ((parts[1]?.getD "" ++ "000").take 3).toString
  min 2147483647 (((parts.headD "").toNat?.getD 0) * 1000 + ms.toNat?.getD 0)

inductive Step where
  | token (value : String)
  | pending (delay : Nat)
  | invalid

def step (status : Nat) (body : Json) (retry : String) : Step :=
  if status == 200 then
    let value := body.text "token"
    if Login.usable value then .token value else .invalid
  else if status == 202 then .pending (waitMs retry)
  else .invalid

def pollRequest (d : Dialog) : Request := {url := d.poll.format, cache := false}

end Vnpm.Registry.WebAuth
