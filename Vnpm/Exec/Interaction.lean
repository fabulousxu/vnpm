import Vnpm.Config.Input

namespace Vnpm.Exec

/-- Nonempty environment variables recognized by ci-info in the pinned
    CLI. Vendor predicates which also require BUILD_ID, RUN_ID, CI_NAME
    or CI are implied by the respective general check. -/
def markers := [
  "BUILD_ID","BUILD_NUMBER","CI","CI_APP_ID","CI_BUILD_ID","CI_BUILD_NUMBER","CI_NAME",
  "CONTINUOUS_INTEGRATION","RUN_ID","AGOLA_GIT_REF","ALPIC_HOST","AC_APPCIRCLE","APPVEYOR",
  "CODEBUILD_BUILD_ARN","TF_BUILD","bamboo_planKey","BITBUCKET_COMMIT","BITRISE_IO","BUDDY_WORKSPACE_ID",
  "BUILDKITE","CIRCLECI","CIRRUS_CI","CF_PAGES","WORKERS_CI","CF_BUILD_ID","CM_BUILD_ID","DRONE",
  "DSARI","EARTHLY_CI","EAS_BUILD","GERRIT_PROJECT","GITEA_ACTIONS","GITHUB_ACTIONS","GITLAB_CI",
  "GO_PIPELINE_LABEL","BUILDER_OUTPUT","HARNESS_BUILD_ID","HUDSON_URL","LAYERCI","MAGNUM","NETLIFY",
  "NEVERCODE","PROW_JOB_ID","RELEASE_BUILD_ID","RENDER","SAILCI","SCREWDRIVER","SEMAPHORE","STRIDER",
  "TEAMCITY_VERSION","TRAVIS","VELA","NOW_BUILDER","VERCEL","APPCENTER_BUILD_ID","CI_XCODE_PROJECT","XCS"]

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
