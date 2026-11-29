module Vimamsa

  # One change to a whole document, as a walk from its start:
  #   retain(n)     keep the next n characters
  #   delete(text)  remove the next characters, which are `text`
  #   delete(n)     remove the next n characters (the text is read on apply)
  #   insert(text)  add text here
  # The rest of the document after the last operation is kept (the trailing
  # retain is implicit), so a changeset doesn't depend on the document length.
  #
  #   cs = ChangeSet.new.retain(6).delete("world").insert("there!")
  #   cs.apply("hello world")         # => "hello there!"
  #   cs.invert.apply("hello there!") # => "hello world"
  #
  # Positions and lengths count characters, as String#[] does.
  #
  # Stored as a flat array of [op, value] pairs, op :retain / :delete /
  # :insert. Neighbors of the same kind are merged, and at one position deletes
  # come before inserts, so equal changes have equal operations (==).
  #
  # Every edit of a Buffer is a ChangeSet (Buffer#add_change, #apply_changeset).
  class ChangeSet
    OPS = [:retain, :delete, :insert].freeze

    # One edit at pos: delete (the deleted text, or its length when the text
    # isn't known yet) and then insert. The usual case; a changeset with
    # several edits is built with retain / delete / insert.
    def self.edit(pos, delete: "", insert: "")
      new.retain(pos).delete(delete).insert(insert)
    end

    def self.insert(pos, text) = edit(pos, insert: text)
    def self.delete(pos, text_or_len) = edit(pos, delete: text_or_len)
    def self.replace(pos, old, new_text) = edit(pos, delete: old, insert: new_text)

    # From #to_a
    def self.from_a(arr)
      cs = new
      arr.each do |op, v|
        op = op.to_sym
        raise ArgumentError, "unknown operation #{op.inspect}" unless OPS.include?(op)
        cs.send(op, v)
      end
      cs
    end

    # The buffer version the changeset was built for (Buffer#change sets it),
    # or nil when it may apply to any version whose text matches
    attr_accessor :version

    def initialize
      @ops = []
      @version = nil
    end

    def retain(n)
      check_len(n)
      add(:retain, n) if n > 0
      self
    end

    def delete(text_or_len)
      if text_or_len.is_a?(Integer)
        check_len(text_or_len)
        return self if text_or_len == 0
      else
        text_or_len = text_or_len.to_s
        return self if text_or_len.empty?
      end
      add(:delete, text_or_len)
      self
    end

    def insert(text)
      text = text.to_s
      add(:insert, text) unless text.empty?
      self
    end

    # Characters the changeset reads from the old document (retains + deletes).
    # The document must be at least this long.
    def old_len
      @ops.sum { |op, v| op == :insert ? 0 : len_of(v) }
    end

    # How much longer the document gets (negative: shorter)
    def len_change
      @ops.sum { |op, v| op == :insert ? v.size : (op == :delete ? -len_of(v) : 0) }
    end

    def empty?
      @ops.none? { |op, _v| op != :retain }
    end

    # True when every delete stores its text, so #invert works
    def complete?
      @ops.none? { |op, v| op == :delete && v.is_a?(Integer) }
    end

    # The changed text as a new String; doc is not changed
    def apply(doc)
      apply!(doc.dup)
    end

    # Change doc in place and return it. Deletes given as a length get their text
    # from doc. A delete whose text doesn't match doc, or a changeset longer than
    # doc, raises ArgumentError and leaves doc unchanged.
    def apply!(doc)
      resolve!(doc)
      each_edit { |pos, removed, inserted| doc[pos, removed.size] = inserted }
      doc
    end

    # Check that the changeset fits doc (the document before the change) and
    # take the text of deletes given as a length from it. Raises ArgumentError
    # if it doesn't fit; then the changeset is unchanged.
    def resolve!(doc)
      check_against(doc)
      fill_deletes(doc)
      self
    end

    # Position of the first change, nil for an empty changeset
    def first_pos
      each_edit { |pos, _r, _i| return pos }
      nil
    end

    # Where position p of the old document is after the change (p is a
    # character index, as a cursor or mark). For text inserted exactly at p:
    #   assoc: :before  p stays before the inserted text (on its first
    #                   character)
    #          :after   p moves past it, staying on the character it was on
    # A deleted character maps to the start of what replaced it (:before) or
    # to the end (:after). Positions after the last operation move by the
    # change in length before them.
    def map_pos(p, assoc: :before)
      o = 0 # position in the old document
      n = 0 # position in the new document
      i = 0
      while i < @ops.size
        op, v = @ops[i]
        case op
        when :retain
          return n + (p - o) if p < o + v
          o += v
          n += v
        when :delete
          k = len_of(v)
          if p < o + k
            n += inserted_after(i) if assoc == :after
            return n
          end
          o += k
        when :insert
          # After a delete, the insert is its replacement: it belongs to the
          # deleted range, not to the position after it
          replacing = i > 0 && @ops[i - 1][0] == :delete
          return n if p == o && assoc == :before && !replacing
          n += v.size
        end
        i += 1
      end
      n + (p - o)
    end

    # Two changes made one after another, as one change.
    #   self   turns text A into text B
    #   other  a ChangeSet that turns B into C (made after self was applied)
    # Returns a ChangeSet that turns A directly into C. Text self inserts and
    # other deletes cancels out. Deletes keep their text where both had it.
    #
    # Used for undo: every edit is applied as its own changeset, and when an
    # undo group closes, Buffer#new_undo_group composes the group's changesets
    # (through compose_all) into the one changeset that undo inverts. Typing
    # "a" then "b" at 5:
    #   ChangeSet.insert(5, "a").compose(ChangeSet.insert(6, "b"))
    #   # => insert(5, "ab")
    def compose(other)
      out = ChangeSet.new
      a = @ops.map(&:dup)
      b = other.ops.map(&:dup)
      ia = 0
      ib = 0
      loop do
        opa = a[ia]
        opb = b[ib]
        if opa && opa[0] == :delete
          # removed before other sees the text
          out.delete(opa[1])
          ia += 1
        elsif opb && opb[0] == :insert
          out.insert(opb[1])
          ib += 1
        elsif opa.nil? && opb.nil?
          break
        else
          # Both read the same text: what this one keeps or inserts, and what
          # other keeps or deletes of it. A missing op is the implicit retain.
          ka = opa ? len_of(opa[1]) : nil
          kb = opb ? len_of(opb[1]) : nil
          k = [ka, kb].compact.min
          a_ins = opa && opa[0] == :insert
          b_del = opb && opb[0] == :delete
          if a_ins && b_del
            # inserted by this one, deleted by other: nothing
          elsif a_ins
            out.insert(opa[1][0, k])
          elsif b_del
            out.delete(opb[1].is_a?(Integer) ? k : opb[1][0, k])
          else
            out.retain(k)
          end
          ia += 1 if opa && consume(opa, k)
          ib += 1 if opb && consume(opb, k)
        end
      end
      out.strip_trailing_retain
    end

    # Compose a list of changesets made one after another into one. Pairwise,
    # as a balanced tree, so k small changes cost O(k log k), not O(k^2).
    def self.compose_all(list)
      return ChangeSet.new if list.empty?
      list = list.dup
      while list.size > 1
        list = list.each_slice(2).map { |x, y| y ? x.compose(y) : x }
      end
      list[0]
    end

    # The undo of this change: inserts become deletes and deletes inserts.
    # Needs the deleted texts (complete?; apply fills them in).
    def invert
      raise ArgumentError, "invert needs the deleted text (apply first)" unless complete?
      inv = ChangeSet.new
      @ops.each do |op, v|
        case op
        when :retain then inv.retain(v)
        when :delete then inv.insert(v)
        when :insert then inv.delete(v)
        end
      end
      inv
    end

    # The changes one at a time, front to back: yields (pos, removed, inserted)
    # with pos in the document as it is after the edits before it, so applying
    # them in order with doc[pos, removed.size] = inserted gives #apply.
    # removed is the deleted text, or its length when not known yet; a pure
    # insert has removed "", a pure delete has inserted "".
    def each_edit
      return enum_for(:each_edit) unless block_given?
      pos = 0
      removed = nil
      inserted = nil
      flush = lambda do
        next if removed.nil? && inserted.nil?
        r = removed || ""
        i = inserted || ""
        yield pos, r, i
        pos += i.size
        removed = inserted = nil
      end
      @ops.each do |op, v|
        case op
        when :retain
          flush.call
          pos += v
        when :delete
          # a delete with its text next to one with only a length
          removed = removed.nil? ? v : join_deleted(removed, v)
        when :insert
          inserted = inserted.nil? ? v : inserted + v
        end
      end
      flush.call
      self
    end

    def to_a
      @ops.map(&:dup)
    end

    # Equal when they make the same change: a trailing retain is implicit, so
    # it doesn't count
    def ==(other)
      other.is_a?(ChangeSet) && other.significant_ops == significant_ops
    end
    alias eql? ==

    def hash
      significant_ops.hash
    end

    def inspect
      "#<ChangeSet " + @ops.map { |op, v| "#{op}(#{v.inspect})" }.join(" ") + ">"
    end
    alias to_s inspect

    protected

    def ops
      @ops
    end

    def significant_ops
      @ops[-1] && @ops[-1][0] == :retain ? @ops[0...-1] : @ops
    end

    def strip_trailing_retain
      @ops.pop while @ops[-1] && @ops[-1][0] == :retain
      self
    end

    # Take k characters off the front of op (an [op, value] pair, changed in
    # place); true when nothing is left of it
    def consume(op, k)
      v = op[1]
      if v.is_a?(Integer)
        op[1] = v - k
        return op[1] == 0
      end
      return true if k >= v.size
      op[1] = v[k..]
      false
    end

    private

    # Size of the inserts right after op i (the replacement of a delete)
    def inserted_after(i)
      sum = 0
      j = i + 1
      while j < @ops.size && @ops[j][0] != :retain
        sum += @ops[j][1].size if @ops[j][0] == :insert
        j += 1
      end
      sum
    end

    def join_deleted(a, b)
      a.is_a?(String) && b.is_a?(String) ? a + b : len_of(a) + len_of(b)
    end

    def len_of(v)
      v.is_a?(Integer) ? v : v.size
    end

    def check_len(n)
      raise ArgumentError, "length must be an Integer >= 0, got #{n.inspect}" unless n.is_a?(Integer) && n >= 0
    end

    def add(op, v)
      last = @ops[-1]
      if op == :delete && last && last[0] == :insert
        # A delete right after an insert is the same change as the delete
        # first: keep one order, deletes before inserts
        ins = @ops.pop
        add(:delete, v)
        @ops << ins
        return
      end
      if last && last[0] == op && mergeable?(last[1], v)
        last[1] += v
      else
        @ops << [op, v]
      end
    end

    # Two deletes merge only if both have their text or both only a length
    def mergeable?(a, b)
      a.is_a?(Integer) == b.is_a?(Integer)
    end

    def check_against(doc)
      raise ArgumentError, "changeset reads #{old_len} characters, the document has #{doc.size}" if old_len > doc.size
      pos = 0
      @ops.each do |op, v|
        next if op == :insert
        n = len_of(v)
        if op == :delete && !v.is_a?(Integer) && doc[pos, n] != v
          raise ArgumentError, "delete at #{pos} expected #{v.inspect}, the document has #{doc[pos, n].inspect}"
        end
        pos += n
      end
    end

    # Replace length-only deletes with the text they remove from doc (doc is the
    # old document), then merge neighbors that couldn't merge before
    def fill_deletes(doc)
      return if complete?
      pos = 0
      @ops.each do |o|
        op, v = o
        next if op == :insert
        o[1] = doc[pos, v] if op == :delete && v.is_a?(Integer)
        pos += len_of(v)
      end
      old = @ops
      @ops = []
      old.each { |op, v| add(op, v) }
    end
  end
end
