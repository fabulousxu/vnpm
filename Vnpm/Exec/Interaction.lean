import Vnpm.Config.CI

namespace Vnpm.Exec

/-- Nonempty environment variables recognized by ci-info in the pinned
    CLI. Vendor predicates which also require BUILD_ID, RUN_ID, CI_NAME
    or CI are implied by the respective general check. -/
def markers := [
  "BUILD_ID","BUILD_NUMBER","CI","CI_APP_ID","CI_BUILD_ID","CI_BUILD_NUMBER","CI_NAME",
  "CONTINUOUS_INTEGRATION","RUN_ID"] ++ Config.CI.vendors.flatMap fun (_,rule) =>
    match rule with
    | .present k => [k]
    | .either keys => keys
    | _ => []

def ci (env : Config.Environment) : Bool :=
  env.lookup "CI" != some "false" &&
    ((env.lookup "NODE").any (·.contains "/app/.heroku/node/bin/node") ||
      markers.any fun k => (env.lookup k).any (!·.isEmpty))

inductive Interaction where
  | run | introduce | disabled
  deriving DecidableEq, Repr

def selectMode (interactive tty server : Bool) : Interaction :=
  if !interactive || !tty then .run else if server then .disabled else .introduce

def interaction (shell command : String) (tty : Bool) (env : Config.Environment) : Interaction :=
  selectMode (shell == command) tty (ci env)

def greeting := "\nEntering npm script environment"
def goodbye := "\nType 'exit' or ^D when finished\n"
def disabledMessage := "Interactive mode disabled in CI environment"

end Vnpm.Exec
