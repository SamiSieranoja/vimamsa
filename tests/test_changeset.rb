# ChangeSet (lib/vimamsa/changeset.rb, doc/delta_syntax_plan.md step 1):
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
end
