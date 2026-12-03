# Ferrum/CDP helpers — pure-Ruby replacements for the Playwright-specific
# operations the system specs used pre-#497. Cuprite exposes the underlying
# Ferrum::Browser at `page.driver.browser`. See /docs/developer/testing.
module CdpHelpers
  def cdp_browser
    page.driver.browser
  end

  # Inject/run JS as a statement (no implicit `return`). Ferrum's `evaluate`
  # wraps the source in `function(){ return X }`, which breaks UMD bundles like
  # axe-core that self-assign to `window`; `execute` runs the raw statement.
  def cdp_execute(js)
    cdp_browser.execute(js)
  end

  def cdp_evaluate(js)
    cdp_browser.evaluate(js)
  end

  # Await an async expression. The JS must resolve by calling the LAST argument:
  # `...then(v => arguments[arguments.length - 1](v))`. Returns the resolved value.
  def cdp_evaluate_async(js, wait: 20)
    cdp_browser.evaluate("await new Promise(function (resolve) { (function () { #{js}\n }).call(null, resolve) })", timeout: wait)
  end

  # Register a script that runs before page scripts on every SUBSEQUENT
  # navigation (Playwright's add_init_script). Call BEFORE `visit`.
  def cdp_add_init_script(source)
    cdp_command("Page.addScriptToEvaluateOnNewDocument", source: source)
  end

  # DOM key names ferrum's keyboard doesn't recognize as-is — it only knows
  # its own short aliases (:down/:up/:left/:right) for the arrow keys.
  ARROW_KEY_ALIASES = { "ArrowDown" => :Down, "ArrowUp" => :Up, "ArrowLeft" => :Left, "ArrowRight" => :Right }.freeze

  # Press a single key ("Enter", "Tab", "Escape", "Space", "ArrowDown", " ", "a")
  # or a Playwright-style "+"-joined combo ("Control+Shift+KeyA", "Shift+F10").
  # Modifier tokens (Control/Shift/Alt/Meta/Command) precede the final token;
  # a trailing "Key<X>" token (Playwright's physical-key naming) resolves to
  # the bare letter so the dispatched event's `key` matches what JS listeners
  # read (`event.key.toLowerCase() === "a"`, not `event.code`).
  def cdp_press(key)
    tokens = key.to_s.split("+")
    final = resolve_key_token(tokens.pop)
    modifiers = tokens.map { |t| t.downcase.to_sym }
    cdp_browser.keyboard.type(modifiers.empty? ? final : modifiers + [ final ])
  end

  def cdp_click_at(x, y)
    cdp_browser.mouse.click(x: x, y: y)
  end

  def cdp_clear_cookies
    cdp_browser.cookies.clear
  end

  def cdp_command(method, **params)
    cdp_browser.page.command(method, **params)
  end

  def cdp_resize(width, height)
    cdp_browser.page.resize(width: width, height: height)
  end

  def cdp_emulate_reduced_motion
    cdp_command("Emulation.setEmulatedMedia", features: [ { name: "prefers-reduced-motion", value: "reduce" } ])
  end

  # The block gets each matching request and must continue, abort or respond to it;
  # a non-match falls through to later intercepts, then ferrum's default continue.
  def cdp_intercept(pattern)
    cdp_browser.network.intercept
    cdp_browser.on(:request) do |request|
      matched = pattern.is_a?(Regexp) ? request.match?(pattern) : request.url.include?(pattern)
      next unless matched

      request.status = :held # ferrum continues an unhandled request when the block returns
      begin
        yield(request)
      rescue StandardError
        request.continue if request.status?(:held)
        raise
      end
    end
  end

  private

  # Resolve one "+"-split token from cdp_press into what ferrum's
  # Keyboard#type expects: named keys (Symbol, via ferrum's own alias table)
  # or literal characters (String — ferrum's Symbol lookup is a hard #fetch
  # that KeyErrors on anything outside its curated alias list, e.g. :a or
  # :arrowdown, so single characters must stay Strings).
  def resolve_key_token(token)
    return :Space if token == " "

    letter = token[/\AKey([A-Za-z])\z/, 1]
    return letter.downcase if letter

    ARROW_KEY_ALIASES.fetch(token) { token.length == 1 ? token : token.to_sym }
  end
end

RSpec.configure do |config|
  config.include CdpHelpers, type: :system

  # The computed accessibility tree for one DOM node, as Chrome hands it to
  # assistive technology: role, name, and properties such as focused and live
  # (#758). Deterministic where a screen reader's choice of words is not.
  # Ferrum wraps no Accessibility domain, so these are raw CDP commands.
  def ax_node_for(selector)
    cdp_command("Accessibility.enable")
    node = cdp_browser.at_css(selector) or raise ArgumentError, "no DOM node for #{selector}"
    cdp_command("Accessibility.getPartialAXTree", nodeId: node.node_id, fetchRelatives: false).fetch("nodes").first
  end

  def ax_role(selector) = ax_node_for(selector).dig("role", "value")

  def ax_name(selector) = ax_node_for(selector).dig("name", "value")

  def ax_property(selector, name)
    ax_node_for(selector).fetch("properties", []).find { |prop| prop["name"] == name }&.dig("value", "value")
  end
end
