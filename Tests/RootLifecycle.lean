import Vnpm.Proofs.RootLifecycle

namespace Tests.RootLifecycle

open Vnpm Vnpm.Lifecycle.Install

def run : IO Unit := do
  let bare := events "install" false false []
  let ci := events "ci" false false ["ignored"]
  let phases := [Moment.beforeResolve, .afterCleanup, .afterInstall]
  let all := ["preinstall","install","postinstall","prepublish","preprepare","prepare","postprepare"]
  unless phases.flatMap bare == all && phases.flatMap ci == all &&
      bare .afterCleanup == [] && ci .beforeResolve == [] &&
      phases.all (fun m => (events "install" false false ["x"] m).isEmpty &&
        (events "install" false true [] m).isEmpty && (events "update" false false [] m).isEmpty &&
        (events "ci" true false [] m).isEmpty) do
    throw (IO.userError "root lifecycle phase selection")
  let pkg := Json.obj [("scripts",.obj [("preinstall",.str "explicit")])]
  let empty := Json.obj []
  unless script pkg "preinstall" true == some (.str "explicit") &&
      script pkg "install" true == none && script empty "install" true == some (.str "node-gyp rebuild") &&
      script (empty.set "gypfile" (.bool false)) "install" true == none &&
      script empty "prepare" true == none && script empty "install" false == none do
    throw (IO.userError "root node-gyp fallback")
  unless nested "install-test" == some "install" && nested "install-ci-test" == some "ci" &&
      nested "test" == none && proceed 0 && !proceed 1 && !proceed 255 do
    throw (IO.userError "install/test short-circuit")
  IO.println "Root lifecycle phases, node-gyp fallback and nested test status passed."

end Tests.RootLifecycle
