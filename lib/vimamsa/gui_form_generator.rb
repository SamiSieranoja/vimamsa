
module Vimamsa
# PopupFormGenerator.new().run
class PopupFormGenerator
  # Modal popups are serialized: only one is visible at a time. Presenting two
  # transient modal windows together (e.g. the session-restore dialog and a
  # startup file's autosave dialog at startup) makes them grab input from each
  # other and get stuck, so queue any popup requested while another is active
  # and show it once the active one closes.
  @@popup_active = nil
  @@popup_queue = []

  # Present the next queued popup, if any. Called when the active popup closes.
  def self.advance_popup_queue
    @@popup_active = nil
    nxt = @@popup_queue.shift
    nxt&.present_now
  end

  # Test/utility hook: forget any queued/active popups.
  def self.reset_popup_queue
    @@popup_active = nil
    @@popup_queue = []
  end

  def self.popup_active? = !@@popup_active.nil?
  def self.popup_queue_size = @@popup_queue.size

  # The form's keys go through the key bindings, in form mode (form_input.rb)
  attr_reader :form

  def submit()
    for id, field in @vals
      @ret[id] = field.text
    end
    # Back to the editor's mode before the callback, which may change it
    @form.deactivate
    if !@callback.nil?
      run_dialog_callback("form submit") { @callback.call(@ret) }
    end
    close
  end

  # Close this popup and present the next queued one, if any. All close paths
  # (submit, cancel, escape, window close) route through here. GTK4 has no
  # widget "destroy" signal to hook, so the queue is advanced explicitly.
  def close
    @form.deactivate
    @window.destroy
    PopupFormGenerator.advance_popup_queue if @@popup_active.equal?(self)
  end

  def initialize(params = nil)
    @ret = {}
    @window = make_modal_window()
    # params = {}
    # params["inputs"] = {}
    # params["inputs"]["search"] = { :label => "Search", :type => :entry }
    # params["inputs"]["replace"] = { :label => "Replace", :type => :entry }
    # params["inputs"]["btn1"] = { :label => "Replace all", :type => :button }
    # params[:callback] = proc { |x| puts "====="; puts x.inspect; puts "=====" }

    @callback = params[:callback]
    @form = FormInput.new(@window, submit: method(:submit), cancel: method(:close))
    # Window manager close (title-bar X): advance the queue too, then let GTK
    # destroy the window (return false). Programmatic closes go through #close.
    @window.signal_connect("close-request") do
      @form.deactivate
      PopupFormGenerator.advance_popup_queue if @@popup_active.equal?(self)
      false
    end

    frame = Gtk::Frame.new()
    frame.margin = 8

    @window.set_child(frame)

    # @window.title = params["title"]

    # @callback = params["callback"]

    vbox = Gtk::Box.new(:vertical, 8)
    vbox.margin = 8

    frame.set_child(vbox)

    if params.has_key?("title")
      infolabel = Gtk::Label.new
      infolabel.markup = params["title"]
      vbox.append(infolabel)
    end

    add_list(vbox, params["list"]) if params["list"]

    hbox = Gtk::Box.new(:horizontal, 8)
    @vals = {}
    @default_button = nil

    params["inputs"].each do |id, elem|
      if elem[:type] == :button
        button = Gtk::Button.new(:label => elem[:label])
        hbox.append(button)
        if elem[:default_focus] == true
          @default_button = button
        end
        button.signal_connect "clicked" do
          @ret[id] = "submit"
          submit
        end
        @form.add_button(button)
      elsif elem[:type] == :entry
        label = Gtk::Label.new(elem[:label])
        entry = Gtk::Entry.new
        if elem.has_key?(:initial_text)
          entry.text = elem[:initial_text]
        end
        hbox.append(label)
        hbox.append(entry)
        @vals[id] = @form.add_field(entry)
      end
    end  # each

    vbox.append(hbox)

    cancel_button = Gtk::Button.new(:label => "Cancel")
    cancel_button.signal_connect "clicked" do
      close
    end
    hbox.append(cancel_button)
    @form.add_button(cancel_button)
    @cancel_button = cancel_button
    return
  end

  # The list given as params["list"] (tests)
  attr_reader :list_tree

  # A list of items (plain text) under the title: all of them, scrollable.
  # The buttons keep the focus (enter answers); up/down/pageup/pagedown move
  # the list's selection, which scrolls it.
  def add_list(vbox, items)
    store = Gtk::ListStore.new(String)
    items.each { |x| store.append[0] = x.to_s }
    tree, sw = build_list_tree(store, single_click: false)
    tree.focusable = false
    sw.max_content_height = 400
    sw.propagate_natural_height = true
    sw.min_content_width = 400
    sw.propagate_natural_width = true
    vbox.append(sw)
    @list_tree = tree
    @list_size = items.size
    list_select(0) if @list_size > 0
    @form.key_handlers = {
      up: proc { list_move(-1) },
      down: proc { list_move(1) },
      page_up: proc { list_move(-10) },
      page_down: proc { list_move(10) },
    }
  end

  # Row selected with the keys
  attr_reader :list_selected_index

  def list_move(d)
    return if @list_size.to_i == 0
    list_select(((@list_selected_index || 0) + d).clamp(0, @list_size - 1))
  end

  def list_select(i)
    @list_selected_index = i
    path = Gtk::TreePath.new(i.to_s)
    @list_tree.selection.select_path(path)
    @list_tree.scroll_to_cell(path, nil, false, 0.0, 0.0)
  end

  def run
    # If another popup is already showing, queue this one; it is presented when
    # the active popup closes (see advance_popup_queue).
    if @@popup_active && !@@popup_active.instance_variable_get(:@window).destroyed?
      @@popup_queue << self
      return @window
    end
    present_now
  end

  # Actually show the window now and mark it as the active popup.
  def present_now
    @@popup_active = self
    @window.present
    @form.activate
    if !@default_button.nil?
      @form.focus_item(@default_button)
    else
      @form.focus(0)
    end
    @window.set_focus_visible(true)
    @window
  end
end
end # module Vimamsa
