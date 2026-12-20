import Vnpm.Registry.Access

namespace Tests.Access

open Vnpm Registry.Access Registry.Http

private def check (ok : Bool) (why : String) : IO Unit := unless ok do throw (IO.userError why)

def run : IO Unit := do
  check (Setting.parse "2fa=none" == Setting.parse "mfa=none") "MFA synonyms"
  check (Setting.parse "mfa=publish" == some (.mfa (some false))) "MFA publish"
  check (Setting.parse "mfa=automation" == some (.mfa (some true))) "MFA automation"
  check (Setting.parse "status=restricted" == none && Permission.parse "write" == none) "invalid inputs"
  let e := Registry.Access.split "@group:team"
  check (packageListPath e == "/-/team/group/team/package") "list team packages"
  let some put := permissions e (some "@s/p") (some .write) false | throw (IO.userError "grant")
  let some body := put.data.bind String.fromUTF8? | throw (IO.userError "permission body")
  check (body == "{\"package\":\"@s/p\",\"permissions\":\"read-write\"}") "grant body"
  check ((permissions e none (some .read) false).isNone) "missing name"
  let calls ← IO.mkRef (#[] : Array String)
  for status in [200,401,403,404,500] do
    calls.set #[]
    let (p,_) ← lookup e fun path => do
      calls.modify (·.push path)
      return .ok {url := path,status,reason := "",headers := [],body := .empty}
    let expected := if status == 404 then #[packageListPath e,personal e] else #[packageListPath e]
    check ((← calls.get) == expected && expected.back? == some p) "package lookup fallback"
  let data := outputs (.obj [("dev",.str "read"),("admin",.str "write")])
  check (lines data "" == ["admin: read-write","dev: read-only"] && lines data "dev" == ["dev: read-only"])
    "display permission"
  IO.println "Permission bodies, 404-only fallback, visibility and MFA settings passed."

end Tests.Access
