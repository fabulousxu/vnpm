import Vnpm.Api.ArbPrintable
import Vnpm.Lockfile.Rebuild
import Vnpm.Lockfile.Yarn

namespace Vnpm.Api.ArbLockMeta
open ArbDecision Lockfile

def packageFields := pkgMetaKeys.map (fun key => (key,(key.dropPrefix "_").toString))

def nodeFields := ["integrity","inBundle","hasInstallScript","patched",
  "packageExtensionsApplied","npmExtensionApplied"]

def mode : Tree String String :=
  .ask "truthy"
    (.ask "license" (.leaf "type")
      (.ask "empty" (.leaf "omit") (.leaf "copy")))
    (.leaf "omit")

def needsName : Tree String Bool :=
  .ask "named"
    (.ask "root" (.leaf true)
      (.ask "alias" (.leaf true) (.ask "differentFolder" (.leaf true) (.leaf false))))
    (.leaf false)

def resolve : Tree String String :=
  .ask "known" (.ask "registry" (.leaf "option") (.leaf "keep")) (.leaf "skip")

def keepResolution (registry hide : Bool) : Bool := !(registry && hide)

def flags (extra : Bool) : List String :=
  if extra then ["extraneous"] else ["peer","dev","optional","devOptional"]

def folderName (parent base : String) :=
  if parent.startsWith "@" then parent ++ "/" ++ base else base

def strings (keys : List String) := Json.arr (keys.map Json.str)

def rules : Json := .obj [
  ("package",.arr (packageFields.map fun (key,name) => .arr [.str key,.str name])),
  ("node",strings nodeFields), ("mode",mode.encode id Json.str),
  ("name",needsName.encode id Json.bool), ("resolved",resolve.encode id Json.str),
  ("ordinary",strings (flags false)), ("extra",strings (flags true)),
  ("mixed",ArbPrintable.mixed.encode id Json.bool),
  ("keep",.arr ([false,true].map fun hide => .bool (keepResolution true hide)))]

def pin (name version url : String) : Json → Result
  | .null => .ok (.str (Yarn.pin name version url none))
  | .arr [.str found,.str v] => .ok (.str (Yarn.pin name version url (some (found,v))))
  | _ => .error invalid

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "folder",.str parent,.str base] => .ok (.str (folderName parent base))
  | .arr [.str "source",.bool registry,.str url] =>
    .ok (.arr [.bool (Yarn.registrySource registry url),.str (Yarn.normalize url)])
  | .arr [.str "pin",.str name,.str version,.str url,tgz] => pin name version url tgz
  | _ => .error invalid

end Vnpm.Api.ArbLockMeta
