namespace Vnpm.Exec.Lease

/-- The wall clock is in milliseconds. Filesystem observations use
    nanoseconds. A lock exactly one minute old has not yet expired. -/
def expired (now stamp : Int) : Bool := stamp + 60000000000 < now * 1000000

def first : Nat := 100

def next (delay : Nat) : Nat := min 5000 (2 * delay)

structure Observation where
  device : String
  inode : String
  stamp : Int
  precise : Bool
  deriving Repr

def rounded (nanos : Int) : Int := (nanos + 500000000) / 1000000000

def owned (prior current : Observation) : Bool :=
  !prior.inode.isEmpty && prior.device == current.device && prior.inode == current.inode &&
    prior.precise == current.precise &&
    (if prior.precise then prior.stamp == current.stamp else rounded prior.stamp == rounded current.stamp)

def renew (active : Bool) (prior current : Observation) : Bool :=
  active && owned prior current

end Vnpm.Exec.Lease
