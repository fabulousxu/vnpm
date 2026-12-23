import Vnpm.Api.ConfigCatalog
import Vnpm.Api.ConfigType
import Vnpm.Api.ConfigSelection
import Vnpm.Api.ConfigStore
import Vnpm.Api.ConfigField
import Vnpm.Api.ConfigNotice
import Vnpm.Api.ConfigLoad
import Vnpm.Api.ConfigExport
import Vnpm.Api.ConfigRoot
import Vnpm.Api.ConfigProjection
import Vnpm.Api.ConfigHelp
import Vnpm.Api.ConfigDefinition
import Vnpm.Api.ConfigText
import Vnpm.Api.ConfigAgent

namespace Vnpm.Api.ConfigPure

/-- Only stateless operations on explicit inputs. Project discovery and
    writes stay outside this synchronous session. -/
def handlers : List (String × (Json → Result)) := [
  ("config.catalog",ConfigCatalog.plan),
  ("config.descriptions",ConfigType.descriptions),
  ("config.semver",ConfigType.version),
  ("config.selection",ConfigSelection.plan),
  ("config.store",ConfigStore.plan),
  ("config.fields",ConfigField.plan),
  ("config.flags",ConfigNotice.flags),
  ("config.exclusive",ConfigLoad.exclusive),
  ("config.register",ConfigLoad.register),
  ("config.global",ConfigLoad.global),
  ("config.environment",ConfigLoad.environment),
  ("config.unknown",ConfigNotice.unknown),
  ("config.export",ConfigExport.plan),
  ("config.project",ConfigRoot.project),
  ("config.projection",ConfigProjection.plan),
  ("config.help",ConfigHelp.plan),
  ("config.definition",ConfigDefinition.plan),
  ("config.replace",ConfigText.replacements),
  ("config.agent",ConfigAgent.plan),
  ("config.list",ConfigText.scripts)]

def dispatch (method : String) (data : Json) : Result :=
  match handlers.lookup method with
  | some run => run data
  | none => .error unknown

end Vnpm.Api.ConfigPure
