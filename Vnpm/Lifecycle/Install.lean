import Vnpm.Lifecycle.Review

namespace Vnpm.Lifecycle.Install

/-- The npm 12 CLI invokes root hooks independently of the builder's
    dependency policy. CI checks the lock and clears modules first.
    Neither dry-run nor package-lock-only suppress these root events. -/
inductive Moment where
  | beforeResolve | afterCleanup | afterInstall
  deriving DecidableEq, Repr

def after := ["install","postinstall","prepublish","preprepare","prepare","postprepare"]

def events (command : String) (ignore globalMode : Bool) (added : List String)
    (moment : Moment) : List String :=
  if ignore || globalMode then []
  else if command == "ci" then
    match moment with
    | .beforeResolve => []
    | .afterCleanup => ["preinstall"]
    | .afterInstall => after
  else if command == "install" && added.isEmpty then
    match moment with
    | .beforeResolve => ["preinstall"]
    | .afterCleanup => []
    | .afterInstall => after
  else []

def script (pkg : Json) (event : String) (gyp : Bool) : Option Json :=
  let value := (pkg.get "scripts").get event
  if Package.Update.truthy value then some value
  else if event == "install" && gyp && Review.considerGyp pkg then some (.str "node-gyp rebuild")
  else none

def nested (command : String) : Option String :=
  if command == "install-test" then some "install"
  else if command == "install-ci-test" then some "ci"
  else none

def proceed (exitCode : UInt32) := exitCode == 0

end Vnpm.Lifecycle.Install
