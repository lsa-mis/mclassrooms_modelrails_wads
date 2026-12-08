module FloorPlanEditorHelpers
  def stage_selector = "[data-hotspot-editor-target='stage']"

  def click_stage(x_pct, y_pct)
    width, height = page.evaluate_script("(function(r){ return [r.width, r.height] })(document.querySelector(\"#{stage_selector}\").getBoundingClientRect())")
    find(stage_selector).click(x: width * (x_pct - 50) / 100.0, y: height * (y_pct - 50) / 100.0)
  end

  def card_for(room) = find("li[data-room-id='#{room.id}']")

  def with_hover_support(hover)
    page.execute_script("window.matchMedia = (query) => ({ matches: #{!hover} && query.includes('hover: none'), addEventListener() {}, removeEventListener() {} })")
  end

  def as_touch_screen = with_hover_support(false)

  def as_mouse = with_hover_support(true)
end

RSpec.configure do |config|
  config.include FloorPlanEditorHelpers, type: :system
end
