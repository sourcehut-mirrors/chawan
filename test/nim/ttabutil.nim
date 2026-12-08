import std/unittest

import utils/chahash
import utils/tabutil

type
  TestMapItem = ref object of RootObj
    hcache: Hash
    n: int

  TestMap = object
    tab: seq[TestMapItem]
    load: int

proc tabIsEmpty(item: TestMapItem): bool =
  item == nil

proc tabKeyEq(item: TestMapItem; n: int): bool =
  item.n == n

proc tabHashFast(item: TestMapItem): Hash =
  item.hcache

proc put0(map: var TestMap; item: TestMapItem) =
  let mask = map.tab.len - 1
  let hcache = item.hcache
  var item = item
  var home = hcache and mask
  for i, it in map.tab.mtabPairs(hcache):
    if it == nil:
      it = item
      break
    if tabSwap(home, it.hcache, i, mask): # displace
      swap(it, item)

proc put(map: var TestMap; n: int) =
  let item = TestMapItem(n: n, hcache: n.hash())
  for it in map.tab.prepareTableAdd(map.load, init = 16):
    if it != nil:
      map.put0(it)
  map.put0(item)
  inc map.load

proc del(map: var TestMap; n: int) =
  tabDelImpl(map.tab, map.load, n, hash(n))

proc `$`(item: TestMapItem): string {.used.} =
  $item.n

proc main() =
  block:
    var map = TestMap()
    map.put(0)
    map.put(0)
    map.put(0)
    map.put(1)
    check map.tab[1].n == 0
    map.del(0)
    check map.load == 1
    check map.tab[1].n == 1
  block:
    var map = TestMap()
    map.put(15)
    map.put(15)
    map.put(15)
    map.put(0)
    check map.tab[0].n == 15
    map.del(15)
    check map.load == 1
    check map.tab[0].n == 0
  block:
    var map = TestMap()
    map.put(15)
    map.put(15)
    map.put(15)
    for i in 0 ..< 4:
      map.put(i)
    check map.tab[0].n == 15
    map.del(15)
    check map.load == 4
    for i in 0 ..< 4:
      check map.tab[i].n == i
  block:
    var map = TestMap()
    map.put(2)
    map.put(2)
    map.put(3)
    map.put(3)
    map.put(3)
    check map.tab[2].n == 2
    check map.tab[3].n == 2
    check map.tab[4].n == 3
    check map.tab[5].n == 3
    check map.tab[6].n == 3
    map.del(2)
    check map.load == 3
    check map.tab[3].n == 3
    check map.tab[4].n == 3
    check map.tab[5].n == 3

main()
