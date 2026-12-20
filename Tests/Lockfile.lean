import Vnpm.Runtime.Lockfile

namespace Tests.Lockfile

open Vnpm Vnpm.Lockfile

def run : IO Unit := do
  -- workspaces/arborist/test/shrinkwrap.js: reset, future versions, malformed files, ancient locks.
  let .ok empty := load {} (parse "") | throw (IO.userError "missing lock")
  let .ok corrupt := load {} (parse "{") | throw (IO.userError "bad lock")
  unless !empty.loaded && empty.loadingError.isNone && !corrupt.loaded &&
      (corrupt.loadingError.map (·.code)) == some "EJSONPARSE" &&
      (requireVirtual corrupt).toOption.isNone do throw (IO.userError "virtual lock prerequisites")
  let .ok legacy := load {} (parse "{\"lockfileVersion\":1,\"dependencies\":{}}") |
    throw (IO.userError "legacy lock")
  unless legacy.ancient && legacy.needsLegacy && legacy.version == .num 3 &&
      legacy.originalVersion == some (.num 1) do throw (IO.userError "legacy version inference")
  let .error err := load { requested := some 1 } (parse "{\"lockfileVersion\":5}") |
    throw (IO.userError "future lock accepted")
  unless err.code == "ELOCKFILEVERSION" do throw (IO.userError "wrong lock version error")
  let raw := "{\n<<<<<<< ours\n\"v\": 1,\n=======\n\"remote\":2,\n>>>>>>> end\n\"lockfileVersion\":4\n}"
  let .ok merged := load {} (parse raw) | throw (IO.userError "conflicted lock")
  unless merged.loaded && merged.version == .num 4 && merged.data.get "v" == .num 1 &&
      merged.data.get "remote" == .num 2 do throw (IO.userError "lock conflict data")
  IO.println "Lock sources, header normalization, conflicts and future versions passed."

end Tests.Lockfile
