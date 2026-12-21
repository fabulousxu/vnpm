import Vnpm.Registry.Pick
import Vnpm.Config.Layers
import Vnpm.Data.PathGlob

namespace Vnpm.Registry.ReleasePolicy

open Config

def patterns (cfg : Layers) : List String :=
  let raw := (cfg.values "min-release-age-exclude").flatMap (·.render.splitOn ",")
  ((raw.map (·.trimAscii.toString)).filter (!·.isEmpty)).eraseDups

/-- Preserve glob escapes and leading separators. A package name is not
    a filesystem path, so path canonicalization could widen the exemption. -/
def matchesName (pattern name : String) : Bool :=
  let pat := ((pattern.replace "@(" "\\@(").replace "?(" "?\\(").splitOn "/"
  pattern == name || Glob.acceptsPath ((name.splitOn "/").foldl Glob.stepPath [pat])

/-- Leading ! and # stay literal, and extended glob groups are disabled. -/
def exempt (name : String) (patterns : List String) : Bool :=
  !name.isEmpty && patterns.any (matchesName · name)

def cutoff (cfg : Layers) (now : Int) : Option Int := Id.run do
  for source in priority do
    if let some absolute := cfg.read source "before" then
      return ReleaseTime.millis absolute.render
    if let some (.number age) := cfg.read source "min-release-age" then
      if age.mantissa == 0 then return none
      return some (now - Decimal.divide (age.mantissa * 86400000) age.exponent)
  return none

def direct (cfg : Layers) (now : Int) (node : String) : Pick.Options :=
  { node, npm := cfg.string "npm-version", includeStaged := cfg.flag "include-staged"
    defaultTag := cfg.string "tag" "latest", before := cutoff cfg now }

def options (cfg : Layers) (name : String) (now : Int) (node : String) : Pick.Options :=
  {direct cfg now node with before := if exempt name (patterns cfg) then none else cutoff cfg now }

end Vnpm.Registry.ReleasePolicy
