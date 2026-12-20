import Vnpm.Registry.Profile

namespace Tests.Profile

open Vnpm Registry.Profile

def run : IO Unit := do
  let raw := Json.obj [("name",.str "alice"),("email",.str "e"),("email_verified",.bool true),
    ("tfa",.obj [("secret",.str "fixture"),("mode",.str "auth-only")]),
    ("_authToken",.str "token"),("password",.str "fixture"),("cidr_whitelist",.null),
    ("homepage",.str ""),("github",.str "me")]
  let info := visible raw
  unless lines info ["name,email","two-factor auth"] false == ["alice\te (verified)\tauth-only"] &&
      column (Json.obj []) "email" true == "(unverified)" &&
      mode (raw.set "tfa" (.obj [("pending",.bool true)])) == some (.str "disabled") do
    throw (IO.userError "profile formatted view")
  for key in ["password","_authToken","cidr_whitelist"] do
    if (info.get? key).isSome then throw (IO.userError "private or missing field")
  if ((info.get "tfa").get? "secret").isSome then throw (IO.userError "profile setup key")
  for invalid in [[],["github"],["name","alice"],["Password","arg"],[" PASSWORD ",""]] do
    if (Registry.Profile.parse invalid).isOk then throw (IO.userError "invalid profile set")
  let .ok (.field "fullname" "John Smith") := Registry.Profile.parse [" FULLNAME ","John","Smith"]
    | throw (IO.userError "profile name and value")
  for (old,next,again) in [("","x","x"),("old","",""),("old","new","wrong")] do
    if (changePassword old next again).isSome then throw (IO.userError "unconfirmed password")
  let some update := changePassword "old" "new" "new" | throw (IO.userError "confirmed password")
  unless shown "password" raw == none && shown "password" (raw.set "password" .null) == some .null do
    throw (IO.userError "password echo")
  let body1 := body raw ⟨"github",.str "",[]⟩
  unless body1 == .obj [("email",.str "e"),("homepage",.null),("github",.null)] do
    throw (IO.userError "typed field whitelist")
  let events ← IO.mkRef ([] : List String)
  let prepare := fun _ => do events.modify (· ++ ["prepare"]); pure update
  let get := fun _ => do events.modify (· ++ ["read"]); pure raw
  let send := fun data secrets => do
    unless data == Json.obj [("email",.str "e"),("password",update.value),("homepage",.null),
        ("github",.str "me")] && secrets == ["old","new"] do throw (IO.userError "password body")
    events.modify (· ++ ["write"])
    pure (Json.obj [])
  for (dry,offline) in [(false,true),(true,true),(true,false)] do
    discard (applyChange dry offline prepare get send)
  let result ← applyChange false false prepare get send
  unless result == some ("password",.obj []) && (← events.get) == ["prepare","read","write"] do
    throw (IO.userError "profile request order")

end Tests.Profile
