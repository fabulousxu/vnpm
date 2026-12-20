import Vnpm.Runtime.Digest

namespace Tests.Integrity

open Vnpm Vnpm.Integrity

def run : IO Unit := do
  -- ssri.checkData: byte streams, multiple algorithms, error precedence and noncanonical encoding.
  let data := "abc".toUTF8
  let sri := "sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0="
  let .ok v ← Runtime.verify sri data | throw (IO.userError "digest verification")
  unless v.data == data && v.measured.render == sri do throw (IO.userError "checked bytes")
  let .error mismatch ← Runtime.verify (sri ++ " sha512-WRONG") data |
    throw (IO.userError "weaker digest overrode strongest digest")
  let .error size ← Runtime.verify sri ByteArray.empty (some 3) |
    throw (IO.userError "unexpected size accepted")
  unless size.code == "EBADSIZE" && mismatch.code == "EINTEGRITY" &&
      (Binary.decode64 "YWJj").isSome && (Binary.decode64 "AB==").isNone &&
      (Binary.decode64 "??").isNone do throw (IO.userError "size or encoding")
  IO.println "Package integrity, measured content, algorithm priority and error checks passed."

end Tests.Integrity
