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

def interaction (shell command : String) (tty : Bool) (env : Config.Environment) : Interaction :=
  if shell != command || !tty then .run else if ci env then .disabled else .introduce

end Vnpm.Exec
