import Vnpm.Data.Uri
import Vnpm.Config.Paths
import Vnpm.Package.Spec.Request

namespace Vnpm.Package.Spec

open Config

structure Local where
  base : String
  archive : Bool
  save : String
  fetch : String
  deriving Repr, DecidableEq

private def pathBody (raw : String) : String :=
  let path := (raw.dropPrefix "file:").toString
  let leading := (path.takeWhile (· == '/')).toString.length
  let tail := (path.drop leading).toString
  if leading ≤ 3 && [".", ".."].contains ((tail.splitOn "/").headD "") then tail else path

private def drive (path : String) : Bool :=
  let part := (path.splitOn "/").headD ""
  part.length == 2 && part.endsWith ":" && part.toList.head?.any Char.isAlpha

def location (raw base home : String) : String × String :=
  let path := pathBody raw
  let spec := Uri.normalizePath path
  if spec == "/~" || spec.startsWith "/~/" then
    ((spec.drop 1).toString, Path.absolute home (spec.drop 3).toString)
  else
    let abs := path.startsWith "/"
    let resolved := if abs || drive path then spec else Uri.normalizePath (base ++ "/" ++ path)
    let fetch := Path.absolute "/" resolved
    (if abs then fetch else Path.relative base fetch, fetch)

def fromFile (raw base home : String) : Local :=
  let (save, fetch) := location raw base home
  let save := "file:" ++ save.replace "\\" "/"
  let save := if save.startsWith "file://" then "file:/" ++ (save.drop 7).toString else save
  { base, archive := tarball raw, save, fetch }

end Vnpm.Package.Spec
