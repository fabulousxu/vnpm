import Vnpm.Registry.Membership

namespace Tests.Membership

open Vnpm Registry.Membership

private def check (ok : Bool) (why : String) : IO Unit := unless ok do throw (IO.userError why)

def run : IO Unit := do
  check (Role.parse "Owner" == none && Role.parse "" == some .developer) "invalid role"
  let members ← IO.mkRef (Json.obj [("a",.str "owner"),("b",.str "admin")])
  let log ← IO.mkRef (#[] : Array String)
  let read := fun _ => do
    log.modify (·.push "GET")
    members.get
  let edit := fun (action : Registry.Submit.Change) => do
    log.modify (·.push action.method.text)
    let some body := action.data.bind String.fromUTF8? | throw (IO.userError "membership body")
    let .ok payload := Json.parse body | throw (IO.userError "invalid membership body")
    if action.method == .delete then members.modify (·.erase (payload.text "user"))
    else members.modify (·.set (payload.text "user") (payload.get "role"))
    pure Json.null
  let _ ← (Org.add "@c" .developer).execute true read edit
  check (← log.get).isEmpty "preview writes"
  let _ ← (Org.add "@c" .developer).execute false read edit
  let some result ← (Org.remove "@b").execute false read edit | throw (IO.userError "missing roster")
  check (roster result == [("a",.str "owner"),("c",.str "developer")]) "incorrect roster"
  check ((← log.get) == #["PUT","DELETE","GET"]) "stale roster read"
  check (filtered (roster result) "c" == [("c",.str "developer")]) "member filter"
  check (values (.arr [.str "Ｘ",.str "😀",.null,.str "😀"]) == [.str "😀",.str "😀",.str "Ｘ"]) "sort or lost duplicate"
  check (listing "s:dev:one" == some ("/-/team/s/dev%3Aone/user?format=cli",true)) "nested colon"
  check (listing "s:" == some ("/-/org/s%3A/team?format=cli",false)) "empty team list"
  check ((Team.destroy.plan ⟨"s",".."⟩ "" false).isNone && (listing ".:m").isNone) "invalid resource"
  check ((stream "bad").isOk == false && (stream "[]").isOk) "stream validation"
  IO.println "Role assignment, membership mutations and ordered scoped team lists passed."

end Tests.Membership
