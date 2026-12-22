import Vnpm.Api.Protocol
import Vnpm.Data.Space

namespace Vnpm.Api.ArbDebug

def words (raw : String) := raw.splitToList fun c : Char => !c.isAlphanum && c != '_'

def enabled (flag debug pkg event : String) (atRoot : Bool) :=
  flag != "0" &&
    (flag == "1" || (words debug).contains "arborist" ||
      (pkg == "@npmcli/arborist" && ["test","snap"].contains event) || atRoot)

def decorate (title : String) (color : Bool) :=
  if color then "\x1b[31m" ++ title ++ "\x1b[39m" else title

def label (pid title : String) (color : Bool) :=
  "\n" ++ pid ++ " " ++ decorate title color ++ " "

def render (pid title body : String) (color : Bool) :=
  let head := label pid title color
  JS.trim (head ++ String.intercalate head ((JS.trim body).splitOn "\n"))

def plan : Json → Result
  | .arr [.str "enabled",.str flag,.str debug,.str pkg,.str event,.bool localDir] =>
    .ok (.bool (enabled flag debug pkg event localDir))
  | .arr [.str "log",.str pid,.str title,.str body,.bool color] => .ok (.str (render pid title body color))
  | _ => .error invalid

end Vnpm.Api.ArbDebug
