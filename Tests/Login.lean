import Vnpm.Runtime.WebLogin

namespace Tests.Login

open Vnpm Registry Config

def run : IO Unit := do
  let base := "https://registry.invalid/mirror/"
  let layer : Layer := {bindings := [("registry",.text base)]}
  let cfg := (Layers.set {} .user layer).set .cli {bindings := [("scope",.text "@org")]}
  let some t := Login.target cfg | throw (IO.userError "explicit registry and scope")
  let doc := Ini.decode "# user\n_token=legacy\n//other.invalid/:_authToken=keep\n"
  let calls ← IO.mkRef ([] : List String)
  let save := fun data => calls.modify (data :: ·)
  for key in ["","false","a b","${OTHER}","xx\n","☃"] do
    if ← Login.persist false false t doc key save then throw (IO.userError "invalid token")
  for options in [(true,true),(true,false),(false,true)] do
    if ← Login.persist options.1 options.2 t doc "session" save then throw (IO.userError "inhibited")
  unless ← Login.persist false false t doc "session" save do throw (IO.userError "valid token")
  let [stored] ← calls.get | throw (IO.userError "unexpected saves")
  let entries := (Ini.decode stored).entries
  unless entries.lookup "@org:registry" == some (.str base) &&
      entries.lookup "//registry.invalid/mirror/:_authToken" == some (.str "session") &&
      entries.lookup "//other.invalid/:_authToken" == some (.str "keep") &&
      (entries.lookup "_token").isNone do throw (IO.userError "credential isolation")
  for raw in ["http://registry.invalid/","https://registry.invalid/mirror","https://user:pass@registry.invalid/",
              "https://registry.invalid/mirror/?a","https://registry.invalid/a%2fb/"] do
    if (Login.target (cfg.set .cli {bindings := [("registry",.text raw)]})).isSome then
      throw (IO.userError "ambiguous registry")
  if (Login.target (cfg.set .project {bindings := [("@org:registry",.text (base ++ "other/"))]})).isSome then
    throw (IO.userError "project replaced login target")
  let page := "https://accounts.invalid/approve"
  for raw in [base ++ "done?q=a+b","https://registry.npmjs.org/done?q=a+b",
              "https://registry.npmjs.org/mirror/done?q=a+b"] do
    let some dialog := WebAuth.dialog t.url page raw | throw (IO.userError "proxy poll rejected")
    let req := WebAuth.pollRequest dialog
    unless req.url == base ++ "done?q=a+b" && !req.cache do throw (IO.userError "proxy poll")
  for raw in [base ++ "../done",base ++ "%2e%2e%2fdone",page,"https://registry.invalid/mirror2/done",
              "http://registry.invalid/mirror/done","https://registry.invalid:4431/mirror/done"] do
    if (WebAuth.dialog t.url page raw).isSome then throw (IO.userError "escaped poll scope")
  unless WebAuth.waitMs "0.002" == 2 && WebAuth.waitMs "3.25" == 3250 &&
      WebAuth.waitMs "bad" == 0 do throw (IO.userError "polling delays")
  let name := String.ofList (List.replicate 214 'a')
  unless (Login.username name).isNone &&
      ["Bob","x y",".bob",name ++ "a","a'b"].all (Login.username · |>.isSome) do
    throw (IO.userError "username validation")
  let key := "//registry.invalid/mirror/-/user/u"
  let some url := Address.parse ("https:" ++ key) | throw (IO.userError "test URL")
  let client := Login.basic (cfg.set .cli {bindings := [(key ++ ":_authToken",.text "old")]}) url "a" "b"
  unless Credentials.authorization client key == some "Basic YTpi" &&
      Credentials.authorization client t.key == none do throw (IO.userError "exact resource credentials")
  IO.println "Login credential persistence, proxy polling and Couch validation passed."

end Tests.Login
