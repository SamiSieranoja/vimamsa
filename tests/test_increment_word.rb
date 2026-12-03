# , ; . (and ctrl-a in vim bindings): increment the word under the cursor.
class TestIncrementWord < VmaTest
  def increment_at(text, pos)
    vma.buf.set_content(text)
    vma.buf.set_pos(pos)
    act "edit.word.increment"
    vma.buf.to_s
  end

  def test_same_result_on_every_character_of_the_word
    "var17".size.times do |i|
      assert_eq "x = var18 + 1\n", increment_at("x = var17 + 1\n", 4 + i), "cursor on char #{i}"
    end
  end

  def test_keys
    vma.buf.set_content("x = var17\n")
    vma.buf.set_pos(7)
    keys(", ; .")
    assert_buf "x = var18\n"
  end

  def test_number_and_flip_terms
    assert_eq "a 42 b\n", increment_at("a 41 b\n", 3)
    assert_eq "item010\n", increment_at("item009\n", 2)
    assert_eq "x = False\n", increment_at("x = True\n", 6)
  end

  def test_off_a_word_or_nothing_to_increment_leaves_text
    assert_eq "x = var17 + 1\n", increment_at("x = var17 + 1\n", 9)
    assert_eq "x = var17 + 1\n", increment_at("x = var17 + 1\n", 10)
    assert_eq "say hello\n", increment_at("say hello\n", 6)
  end
end
