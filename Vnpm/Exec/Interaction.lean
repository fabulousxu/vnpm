import Vnpm.Config.CI

namespace Vnpm.Exec

abbrev markers := Config.CI.markers

def ci := Config.CI.detect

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
