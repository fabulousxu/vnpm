import Vnpm.Registry.TwoFactor

namespace Tests.TwoFactor

open Vnpm Registry.TwoFactor

def run : IO Unit := do
  let enabled := Json.obj [("tfa",.obj [("mode",.str "auth-only")])]
  let pending := Json.obj [("tfa",.obj [("mode",.str "auth-only"),("pending",.bool true)])]
  unless plan (some .authOnly) enabled == .unchanged .authOnly &&
      plan (some .writes) enabled == .enable .writes false &&
      plan (some .authOnly) pending == .enable .authOnly true &&
      plan none pending == .disabled && plan none enabled == .remove do
    throw (IO.userError "two-factor plan")
  for mode in [["auth"],["auth-only","extra"],["AUTH-ONLY"]] do
    if (Registry.TwoFactor.parse mode false false).isOk then throw (IO.userError "invalid setting")
  unless secret "otpauth://foo?secret=1234" == some "1234" &&
      secret "otpauth://totp/acct?issuer=npm&se%63ret=abc%2B%3D#help" == some "abc+=" do
    throw (IO.userError "otpauth secret decoding")
  for url in ["http://foo?secret=x","otpauth://foo","otpauth://?secret=x","otpauth://foo?secret=",
              "otpauth://u:p@foo?secret=x","otpauth://foo?secret=x&secret=y","otpauth://foo?secret=x%00",
              "otpauth://foo?secret=x%0A","otpauth://foo?secret=密钥","otpauth://foo#?secret=abc"] do
    if (secret url).isSome then throw (IO.userError "unsafe enrollment URL")
  let answer := fun items => Json.obj [("tfa",.arr items)]
  unless codes (answer [.str "r1",.str "r2"]) ["r3"] == some ["r1","r2"] do
    throw (IO.userError "recovery codes")
  for data in [[],[Json.str "x",.bool true],[.str ""],[.str "x",.str "private"],[.str "ab\ncd"]] do
    if (codes (answer data) ["private"]).isSome then throw (IO.userError "invalid recovery data")
  let calls ← IO.mkRef ([] : List (Json × Bool))
  let send := fun data allow => do calls.modify (· ++ [(data,allow)]); pure enabled
  let seen ← IO.mkRef 0
  let get := fun _ => do seen.modify (·+1); pure pending
  let step := fun p => do
    let .enable m reset := p | throw (IO.userError "unexpected two-factor action")
    discard (Registry.TwoFactor.write m reset "fixture" send)
  for (dry,offline) in [(true,true),(true,false),(false,true),(false,false)] do
    Registry.TwoFactor.apply dry offline (some .writes) get step
  unless (← seen.get) == 1 && (← calls.get) ==
      [(turnOff "fixture",false),(configure "fixture" .writes,true)] do
    throw (IO.userError "unexpected enrollment sequence")
  let failed : Json → Bool → IO Json := fun data allow => do
    calls.modify (· ++ [(data,allow)])
    throw (IO.userError "reset failed")
  let result ← (Registry.TwoFactor.write .writes true "fixture" failed).toBaseIO
  unless !result.isOk && (← calls.get).length == 3 do throw (IO.userError "continued after failed reset")
  IO.println "Two-factor enrollment, pending resets, terminal-safe setup and recovery codes passed."

end Tests.TwoFactor
