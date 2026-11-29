# ChangeSet (lib/vimamsa/changeset.rb):
# apply, invert and each_edit on plain strings. Not wired into the editor yet.
class TestChangeSet < VmaTest
  ALPHA = ["a", "b", "c", "ä", "€", "\n", "xy", "\n\n", "ö\n"]

  def assert_raises(klass)
    yield
    assert(false, "expected #{klass}, nothing was raised")
  rescue klass
    true
  end

  def rand_text(rng, max = 4)
    Array.new(rng.rand(1..max)) { ALPHA.sample(random: rng) }.join
  end

  def rand_doc(rng)
    Array.new(rng.rand(0..30)) { ALPHA.sample(random: rng) }.join
  end

  # A random changeset for doc. known: deletes store their text; otherwise
  # some are given only as a length.
  def rand_changeset(rng, doc, known: true)
    cs = ChangeSet.new
    pos = 0
    while pos < doc.size && rng.rand < 0.9
      n = rng.rand(1..[doc.size - pos, 5].min)
      case rng.rand(3)
      when 0 then cs.retain(n)
      when 1 then cs.delete(known || rng.rand < 0.5 ? doc[pos, n] : n)
      else
        cs.insert(rand_text(rng))
        next
      end
      pos += n
    end
    cs.insert(rand_text(rng)) if rng.rand < 0.3
    cs
  end

  def test_examples
    cs = ChangeSet.new.retain(6).delete("world").insert("there!")
    assert_eq "hello there!", cs.apply("hello world")
    assert_eq "hello world", cs.invert.apply("hello there!")
    assert_eq 11, cs.old_len
    assert_eq 1, cs.len_change

    assert_eq "Xabc", ChangeSet.insert(0, "X").apply("abc")
    assert_eq "abcX", ChangeSet.insert(3, "X").apply("abc")
    assert_eq "", ChangeSet.delete(0, "abc").apply("abc")
    assert_eq "", ChangeSet.delete(0, 3).apply("abc")
    # a replace over a line break, with non-ASCII text
    assert_eq "aZ€b", ChangeSet.replace(1, "ä\nö", "Z€").apply("aä\nöb")
  end

  def test_doc_not_changed_by_apply
    doc = "hello"
    ChangeSet.insert(1, "X").apply(doc)
    assert_eq "hello", doc
    ChangeSet.insert(1, "X").apply!(doc)
    assert_eq "hXello", doc
  end

  def test_neighbors_merge_and_deletes_come_first
    assert_eq ChangeSet.new.retain(5), ChangeSet.new.retain(2).retain(3)
    assert_eq ChangeSet.new.insert("ab"), ChangeSet.new.insert("a").insert("b")
    assert_eq ChangeSet.new.delete("ab"), ChangeSet.new.delete("a").delete("b")
    assert_eq ChangeSet.new.delete(3), ChangeSet.new.delete(1).delete(2)
    assert_eq ChangeSet.new.delete("ab").insert("X"),
              ChangeSet.new.insert("X").delete("ab")
    assert_eq ChangeSet.new.delete("ab").insert("XY"),
              ChangeSet.new.delete("a").insert("X").delete("b").insert("Y")
    # empty operations are dropped
    assert_eq ChangeSet.new, ChangeSet.new.retain(0).insert("").delete("").delete(0)
    assert ChangeSet.new.retain(4).empty?
    assert !ChangeSet.insert(4, "x").empty?
  end

  def test_length_only_delete_gets_its_text
    cs = ChangeSet.delete(1, 2)
    assert !cs.complete?
    assert_raises(ArgumentError) { cs.invert }
    assert_eq "ad", cs.apply("abcd")
    assert cs.complete?
    assert_eq ChangeSet.new.retain(1).insert("bc"), cs.invert
    # merged with a neighbor that had its text
    cs = ChangeSet.new.delete("a").delete(2)
    cs.apply("abcd")
    assert_eq ChangeSet.new.delete("abc"), cs
  end

  def test_refused_for_another_document
    # longer than the document
    assert_raises(ArgumentError) { ChangeSet.delete(2, 5).apply("abc") }
    assert_raises(ArgumentError) { ChangeSet.new.retain(4).insert("x").apply("abc") }
    # deleted text doesn't match: a changeset built for another version
    doc = "abcdef"
    assert_raises(ArgumentError) { ChangeSet.replace(1, "xx", "Y").apply!(doc) }
    assert_eq "abcdef", doc, "a refused changeset must leave the document unchanged"
  end

  def test_invalid_operations
    assert_raises(ArgumentError) { ChangeSet.new.retain(-1) }
    assert_raises(ArgumentError) { ChangeSet.new.delete(-2) }
    assert_raises(ArgumentError) { ChangeSet.new.retain(1.5) }
    assert_raises(ArgumentError) { ChangeSet.from_a([[:system, "ls"]]) }
  end

  def test_each_edit
    cs = ChangeSet.new.retain(1).delete("b").insert("XY").retain(2).delete("e").insert("Z")
    # positions are in the document as it is after the edits before
    assert_eq [[1, "b", "XY"], [5, "e", "Z"]], cs.each_edit.to_a
    assert_eq [[3, "", "q"]], ChangeSet.insert(3, "q").each_edit.to_a
    assert_eq [[0, "ab", ""]], ChangeSet.delete(0, "ab").each_edit.to_a
    assert_eq [], ChangeSet.new.retain(3).each_edit.to_a
  end

  def test_to_a_round_trip
    cs = ChangeSet.new.retain(2).delete("ä").insert("x\n")
    assert_eq [[:retain, 2], [:delete, "ä"], [:insert, "x\n"]], cs.to_a
    assert_eq cs, ChangeSet.from_a(cs.to_a)
    assert_eq cs, ChangeSet.from_a([["retain", 2], ["delete", "ä"], ["insert", "x\n"]])
  end

  # Random documents and changesets, deletes with and without their text
  def test_random_properties
    rng = Random.new(11)
    500.times do
      doc = rand_doc(rng)
      cs = rand_changeset(rng, doc, known: rng.rand < 0.5)
      ctx = "doc=#{doc.inspect} cs=#{cs.inspect}"

      out = cs.apply(doc)
      assert_eq doc.size + cs.len_change, out.size, ctx
      assert cs.complete?, "apply fills the deleted texts: #{ctx}"

      # undo
      assert_eq doc, cs.invert.apply(out), ctx
      assert_eq cs, cs.invert.invert, ctx

      # each_edit one at a time gives the same text
      s = doc.dup
      cs.each_edit { |pos, removed, inserted| s[pos, removed.size] = inserted }
      assert_eq out, s, ctx

      # a serialized changeset gives the same result
      assert_eq out, ChangeSet.from_a(cs.to_a).apply(doc), ctx
    end
  end
  def test_map_pos_examples
    # "abcdef" -> "abXYcQef": XY inserted at 2, d replaced by Q
    cs = ChangeSet.new.retain(2).insert("XY").retain(1).delete("d").insert("Q")
    assert_eq "abXYcQef", cs.apply("abcdef")
    assert_eq [0, 1, 2, 5, 6, 7, 8], (0..6).map { |p| cs.map_pos(p) }
    assert_eq [0, 1, 4, 6, 6, 7, 8], (0..6).map { |p| cs.map_pos(p, assoc: :after) }
    # an insert at the start and at the end of the document
    assert_eq 0, ChangeSet.insert(0, "xy").map_pos(0)
    assert_eq 2, ChangeSet.insert(0, "xy").map_pos(0, assoc: :after)
    assert_eq 3, ChangeSet.insert(3, "xy").map_pos(3)
    # a deleted range maps to where it was
    assert_eq 1, ChangeSet.delete(1, "bcd").map_pos(3)
    assert_eq 1, ChangeSet.delete(1, "bcd").map_pos(4)
  end

  # Documents of distinct characters, so each character that survives can be
  # found in the result: map_pos must point at it
  def test_map_pos_follows_characters
    rng = Random.new(5)
    pool = ("a".."z").to_a + ("α".."ω").to_a
    300.times do
      doc = pool.sample(rng.rand(0..30), random: rng).join
      cs = ChangeSet.new
      pos = 0
      while pos < doc.size && rng.rand < 0.9
        n = rng.rand(1..[doc.size - pos, 4].min)
        case rng.rand(3)
        when 0 then cs.retain(n)
        when 1 then cs.delete(doc[pos, n])
        else
          cs.insert(Array.new(rng.rand(1..3)) { ["X", "Y", "Z", "1", "2", "\n"].sample(random: rng) }.join)
          next
        end
        pos += n
      end
      out = cs.apply(doc)
      ctx = "doc=#{doc.inspect} cs=#{cs.inspect} out=#{out.inspect}"
      prev = { before: 0, after: 0 }
      (0..doc.size).each do |p|
        b = cs.map_pos(p)
        a = cs.map_pos(p, assoc: :after)
        assert b <= a, "before <= after at #{p}: #{ctx}"
        assert b >= prev[:before] && a >= prev[:after], "monotonic at #{p}: #{ctx}"
        prev = { before: b, after: a }
        next if p == doc.size
        idx = out.index(doc[p])
        assert_eq idx, a, "character #{doc[p].inspect} (:after): #{ctx}" if idx
        # :before is on the character or on text inserted right before it
        assert idx - b == (b...idx).count { |j| !doc.include?(out[j]) }, "(:before) #{p}: #{ctx}" if idx
      end
      assert_eq out.size, cs.map_pos(doc.size), "end of the document: #{ctx}"
    end
  end
  def test_compose_examples
    a = ChangeSet.insert(2, "XY")
    b = ChangeSet.new.retain(3).delete("Yc").insert("Q")
    assert_eq ChangeSet.new.retain(2).delete("c").insert("XQ"), a.compose(b)
    # typing: one insert that grows
    typed = ChangeSet.compose_all(["a", "b", "c"].each_with_index.map { |ch, i| ChangeSet.insert(5 + i, ch) })
    assert_eq ChangeSet.insert(5, "abc"), typed
    # an insert deleted again is nothing
    assert ChangeSet.insert(1, "xy").compose(ChangeSet.delete(1, "xy")).empty?
    # a trailing retain doesn't count for ==
    assert_eq ChangeSet.insert(1, "x"), ChangeSet.insert(1, "x").retain(5)
    assert_eq ChangeSet.new, ChangeSet.compose_all([])
  end

  # Random changesets made one after another
  def test_random_compose
    rng = Random.new(3)
    300.times do
      doc = rand_doc(rng)
      list = []
      cur = doc
      rng.rand(1..6).times do
        cs = rand_changeset(rng, cur, known: rng.rand < 0.7)
        nxt = cs.apply(cur)
        list << cs
        cur = nxt
      end
      ctx = "doc=#{doc.inspect} list=#{list.inspect}"
      both = list[0].compose(list[1] || ChangeSet.new)
      assert_eq (list[1] || ChangeSet.new).apply(list[0].apply(doc)), both.apply(doc), ctx
      all = ChangeSet.compose_all(list)
      assert_eq cur, all.apply(doc), ctx
      # undo of the composed change gives the start text
      assert_eq doc, all.invert.apply(cur), ctx
      # compose is associative
      if list.size >= 3
        x, y, z = list
        assert_eq x.compose(y).compose(z).apply(doc), x.compose(y.compose(z)).apply(doc), ctx
      end
    end
  end
end
