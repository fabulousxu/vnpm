import Vnpm.Api.ArbLockMeta

namespace Vnpm.Api.ArbLegacyWrite
open ArbDecision Lockfile.Rebuild

def version : Tree String String :=
  let plain := Tree.ask "package" (.ask "version" (.leaf "version") (.leaf "skip")) (.leaf "skip")
  let alias := Tree.ask "package" (.ask "name" (.ask "different" (.leaf "alias") plain) plain) plain
  .ask "link" (.leaf "link") (.ask "saved" (.leaf "saved")
    (.ask "git" (.leaf "git") (.ask "root" plain alias)))

def flags : Tree String String :=
  .ask "extra" (.leaf "extraneous") (.ask "link" (.leaf "skip") (.leaf "ordinary"))

def requirements : Tree String String :=
  .ask "any" (.ask "tree" (.leaf "root") (.leaf "dependencies")) (.leaf "skip")

def rules : Json := .obj [("version",version.encode id Json.str),("flags",flags.encode id Json.str),
  ("keys",ArbLockMeta.strings ["peer","devOptional","dev","optional"]),
  ("mixed",ArbPrintable.mixed.encode id Json.bool),("requires",requirements.encode id Json.str)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "rank",.str loc] =>
    let (depth,last) := incomingRank loc
    .ok (.arr [.num depth,.str last])
  | .arr [.str "requires",.str path,.str spec] => .ok (.str (legacySpec path spec))
  | .arr [.str "source",.str kind,.str fromKind] =>
    .ok (.arr [.bool (savedVersion kind),.bool (gitVersion kind fromKind),
      .bool (keepLegacyAddress kind fromKind)])
  | _ => .error invalid

end Vnpm.Api.ArbLegacyWrite
