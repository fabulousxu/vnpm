import Vnpm.Registry.DistTag

namespace Tests.DistTag

open Vnpm Registry.DistTag

def run : IO Unit := do
  let data := Json.obj [("next",.str "1.2.0"),("_etag",.str "ignored"),("Latest",.str "1.0.0")]
  let .ok t := extract "p" data | throw (IO.userError "dist-tag")
  unless lines t == ["Latest: 1.0.0","next: 1.2.0"] && (add t "next" "1.2.0").isNone &&
      add t "x" "1.2.0" == some (.put "1.2.0") && !(remove t "p" "_etag").isOk do
    throw (IO.userError "dist-tag lookup")
  if (checkTag " v1.1 ").isOk || (extract "p" (.obj [("_etag",.null)])).isOk then
    throw (IO.userError "dist-tag range or empty result")
  unless component "'a/b!@%#+" == "'a%2Fb!%40%25%23%2B" do throw (IO.userError "dist-tag encoding")
  for tag in ["",".",".."] do
    if (writePath "/p" tag).isOk then throw (IO.userError "unsafe tag component")
  IO.println "Distribution tags, UTF-16 listing, tag checks and URL encoding passed."

end Tests.DistTag
