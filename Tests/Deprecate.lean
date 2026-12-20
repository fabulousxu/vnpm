import Vnpm.Registry.Deprecate

namespace Tests.Deprecate

open Vnpm Registry.Deprecate

def run : IO Unit := do
  let ctx : Package.Spec.Context := ⟨"/p","/home"⟩
  let .ok spec := Package.Spec.parse ctx "pkg@1" | throw (IO.userError "invalid spec")
  let .ok s := select spec "" | throw (IO.userError "invalid range")
  let fields : Json.Fields := [("1.0.0-alpha",.obj [("deprecated",.str "old")]),
    ("1.2.0",.obj []),("2.0.0",.null),("invalid",.null)]
  let root := Json.obj [("_rev",.str "x"),("versions",.obj fields)]
  let .ok out := update s root fields | throw (IO.userError "failed to remove deprecation")
  let selected := processed s fields
  unless selected == ["1.0.0-alpha","1.2.0"] && out.text "_rev" == "x" &&
      ((out.get "versions").get "1.0.0-alpha").get? "deprecated" == some (.str "") &&
      (request true selected out).isNone && (request false [] out).isNone &&
      (request false selected out).isSome do throw (IO.userError "deprecation selection or PUT")
  let bad := fields ++ [("1.8.0",.null),("1.9.0",.obj [])]
  unless processed s bad == selected && !(update s root bad).isOk do
    throw (IO.userError "null matched version")
  let .ok tag := Package.Spec.parse ctx "pkg@dev" | throw (IO.userError "invalid tag")
  if (select tag "no").isOk then throw (IO.userError "tag accepted as a range")
  IO.println "Deprecation ranges, preview, removal and corrupt records passed."

end Tests.Deprecate
