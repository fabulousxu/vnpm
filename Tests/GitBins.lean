import Vnpm.Archive.GitBins

namespace Tests.GitBins

open Vnpm Vnpm.Archive.GitBins

def run : IO Unit := do
  let pkg := Json.obj [("directories",.obj [("bin",.str "tools")])]
  let paths := #["tools/path","tools/.hidden","tools/z/alpha","tools/a/alpha","tools/a/bravo",
                 "tools/.unsafe/x","tools-longer/y","tools/../outside"]
  let .ok (some bins) := discover pkg paths | throw (IO.userError "missing Git bins")
  unless bins.fields == [("z",.str "tools/z"), ("path",.str "tools/path"), ("a",.str "tools/a"),
      ("alpha",.str "tools/a/alpha"), ("bravo",.str "tools/a/bravo")] do
    throw (IO.userError ("Git directory bin order " ++ bins.render))
  let slash := pkg.set "directories" (.obj [("bin",.str "./tools/")])
  let .ok (some slashBins) := discover slash paths | throw (IO.userError "no trailing-slash bins")
  unless slashBins.text "path" == "tools//path" && slashBins.text "alpha" == "tools//a/alpha" do
    throw (IO.userError "directories.bin spelling")
  let explicit := pkg.set "bin" (.str "tools/path")
  unless (discover explicit paths).toOption == some none &&
      (discover pkg #[]).toOption == some (some (.obj [])) &&
      !(fields (index "tools" paths) "tools" "tools" 1).isOk do
    throw (IO.userError "explicit bin, empty lookup or depth bound")
  IO.println "Git bin discovery: collision order, hidden and unrelated paths, explicit bins and depth bound passed."

end Tests.GitBins
