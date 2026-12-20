import Vnpm.Data.Base64
import Vnpm.SemVer.Version

namespace Vnpm.Integrity

inductive Algorithm where
  | md5 | sha1 | sha224 | sha256 | sha384 | sha512
  deriving Repr, DecidableEq, Inhabited, Ord

def Algorithm.label : Algorithm → String
  | .md5 => "md5"
  | .sha1 => "sha1"
  | .sha224 => "sha224"
  | .sha256 => "sha256"
  | .sha384 => "sha384"
  | .sha512 => "sha512"

def Algorithm.bytes : Algorithm → Nat
  | .md5 => 16
  | .sha1 => 20
  | .sha224 => 28
  | .sha256 => 32
  | .sha384 => 48
  | .sha512 => 64

def algorithms : List Algorithm := [.sha512, .sha384, .sha256, .sha224, .sha1, .md5]

structure Hash where
  alg : Algorithm
  digest : String
  options : String := ""
  deriving Repr, BEq, Inhabited

def Hash.render (h : Hash) := h.alg.label ++ "-" ++ h.digest ++ h.options

def parseHash (s : String) : Option Hash := do
  let name := (s.takeWhile (· != '-')).toString
  let alg ← algorithms.find? (·.label == name)
  let rest := (s.drop (name.length + 1)).toString
  let digest := (rest.takeWhile (· != '?')).toString
  guard (!digest.isEmpty)
  return {alg, digest, options := (rest.drop digest.length).toString}

def parse (s : String) : List Hash := (s.splitToList SemVer.whitespace).filterMap parseHash

def render (hashes : List Hash) : String :=
  let order := (hashes.map (·.alg)).eraseDups
  String.intercalate " " (order.flatMap fun alg =>
    (hashes.filter (·.alg == alg)).map Hash.render)

def strongest (expected : List Hash) : Option Algorithm :=
  algorithms.find? fun alg => expected.any (·.alg == alg)

structure Error where
  code : String
  message : String
  deriving Repr, BEq

def invalid : Error := ⟨"EINTEGRITY", "No valid integrity hashes to check against"⟩

def matchesDigest (expected : List Hash) (actual : Hash) :=
  strongest expected == some actual.alg &&
    expected.any (fun h => h.alg == actual.alg && h.digest == actual.digest)

/-- Only the success branch below constructs verified content. The measurement
    is supplied by the digest backend, whose correctness is a trust assumption. -/
structure Verified where
  private mk ::
  data : ByteArray
  measured : Hash
  expected : List Hash
  accepted : matchesDigest expected measured = true

def failure (expected : List Hash) (data : ByteArray) (actual : Hash)
    (size : Option Nat := none) : Error := Id.run do
  if let some wanted := size then
    if data.size != wanted then
      return ⟨"EBADSIZE", s!"data size mismatch when checking {render expected}.\n  Wanted: {wanted}\n  Found: {data.size}"⟩
  let details := s!"Wanted {render expected}, but got {actual.render}. ({data.size} bytes)"
  return ⟨"EINTEGRITY", s!"Integrity checksum failed when using {actual.alg.label}: {details}"⟩

def accept (expected : List Hash) (data : ByteArray) (actual : Hash)
    (size : Option Nat := none) : Except Error Verified :=
  if (strongest expected).isNone then .error invalid
  else if h : matchesDigest expected actual then .ok ⟨data, actual, expected, h⟩
  else .error (failure expected data actual size)

end Vnpm.Integrity
