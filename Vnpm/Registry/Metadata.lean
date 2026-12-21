import Vnpm.Registry.Http
import Vnpm.Package.Spec.Request

namespace Vnpm.Registry.Metadata

def fullDoc := "application/json"
def installDoc := "application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*"

def headers (target : Package.Spec.Request) (full : Bool) : Http.Headers :=
  [("pacote-version", "22.0.1"), ("pacote-req-type", "packument"),
   ("pacote-pkg-id", "registry:" ++ target.name.getD "undefined"),
   ("accept", if full then fullDoc else installDoc)]

def request (registry : String) (target : Package.Spec.Request) (full : Bool) : Http.Request :=
  let base := (registry.dropEndWhile (· == '/')).toString
  let url := base ++ "/" ++ target.escapedName?.getD "undefined"
  {url, headers := headers target full, packageId := target.asString none none}

def key (url : String) (full : Bool) := (if full then "full:" else "corgi:") ++ url

end Vnpm.Registry.Metadata
