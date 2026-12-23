import Vnpm.Api.ArbDecision
import Vnpm.Resolver.ExtensionRules

namespace Vnpm.Api.ArbIdealFinish
open ArbDecision Resolver.ExtensionRules

inductive Step where
  | check | patches | packageNotes | moduleNotes
  deriving Repr, DecidableEq

def Step.name : Step → String
  | .check => "check"
  | .patches => "patches"
  | .packageNotes => "package"
  | .moduleNotes => "module"

/-- Workspace notices are emitted only after installation requirements
    and patch selection succeed. File discovery is independent of selectors. -/
def steps : List Step := [.check,.patches,.packageNotes,.moduleNotes]
def member := anyOf [["workspace","target"]]
def localFile := anyOf [["workspace","target","nonroot","file"]]

def rules : Json := .obj [
  ("steps",.arr (steps.map (Json.str ∘ Step.name))),
  ("member",member.encode id Json.bool), ("localFile",localFile.encode id Json.bool)]

def notice (message : String × String) : Json := .arr [.str message.1,.str message.2]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "package",.str name] => .ok (notice (ignored "packageExtensions" name))
  | .arr [.str "module",.str name] => .ok (notice (ignored "npm-extension" name))
  | .arr [.str "selector",.str name,.str version] => .ok (notice (matched name version))
  | _ => .error invalid

end Vnpm.Api.ArbIdealFinish
