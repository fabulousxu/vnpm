import Vnpm.Registry.Unpublish

namespace Tests.Unpublish

open Vnpm Registry.Unpublish

def run : IO Unit := do
  let tags := Json.obj [("latest",.str "1.0.0"),("dev",.str "1.0.0"),("canary",.str "old")]
  let versions := Json.obj (["1.0.0","2.0.0-rc.9","1.0.1","2.0.0-rc.12"].map (·,.obj []))
  let doc := Json.obj [("name",.str "@s/p"),("_rev",.str "1-r"),("dist-tags",tags),("versions",versions),
    ("_revisions",.null),("_attachments",.obj [])]
  let v := some "1.0.0"
  let .ok (.revise "1.0.0") := plan "@s/p" v false false doc | throw (IO.userError "revise")
  let .ok .skip := plan "@s/p" v true true doc | throw (IO.userError "preview")
  let .ok .skip := plan "@s/p" (some "other") false false doc | throw (IO.userError "absent")
  let .ok out := rewrite doc "1.0.0" | throw (IO.userError "rewrite")
  let last := doc.set "versions" (.obj [("1.0.0",.obj [])])
  let .ok .removeAll := plan "@s/p" v true false last | throw (IO.userError "forced removal")
  unless (out.get "dist-tags").fields == [("canary",.str "old"),("latest",.str "2.0.0-rc.12")] &&
      (confirmation "@s/p" "1.0.0" out).isOk && !(confirmation "@s/p" "1.0.0" doc).isOk &&
      !(plan "@s/p" v false false last).isOk && !(plan "@s/p" none false false doc).isOk &&
      !(plan "@s/p" v true false .null).isOk &&
      !(revision "other" doc).isOk && !(out.get? "_revisions").isSome &&
      !(out.get? "_attachments").isSome && !safeRevision "../x" && !safeRevision "%2F" do
    throw (IO.userError "unpublish checks")
  IO.println "Unpublish authorization, tag replacement and registry confirmation passed."

end Tests.Unpublish
