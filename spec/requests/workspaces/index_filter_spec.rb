require "rails_helper"

# The client-side filter on the workspaces index only appears once the
# "Other workspaces" list is long enough to be worth scanning (>= 8).
RSpec.describe "Workspaces index filter", type: :request do
  it "renders the filter + its controller once the other list is long (>= 8)" do
    user = create(:user)
    sign_in(user)
    8.times { create(:membership, :owner, user: user, workspace: create(:workspace)) }

    get workspaces_path

    expect(response).to have_http_status(:ok)

    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("section[data-controller='workspace-filter']")).not_to be_nil
    expect(doc.at_css("input#workspace-filter[type='search'][data-workspace-filter-target='input']")).not_to be_nil
    expect(doc.at_css("p[data-workspace-filter-target='empty'][hidden]")).not_to be_nil
  end

  it "omits the filter for a short list" do
    user = create(:user)
    sign_in(user)
    2.times { create(:membership, :owner, user: user, workspace: create(:workspace)) }

    get workspaces_path

    expect(response).to have_http_status(:ok)

    doc = Nokogiri::HTML(response.body)
    expect(doc.at_css("input#workspace-filter")).to be_nil
    expect(doc.at_css("[data-controller='workspace-filter']")).to be_nil
  end

  it "renders the CURRENT pill through UI::Badge (solid primary, canonical chip look)" do
    user = create(:user)
    sign_in(user)
    create(:membership, :owner, user: user, workspace: create(:workspace))

    get workspaces_path

    html = Capybara.string(response.body)
    expect(html).to have_css("span[data-variant='solid'][data-tone='primary']",
      exact_text: I18n.t("workspaces.index.current_badge"))
    expect(html).to have_no_css("span.uppercase", text: I18n.t("workspaces.index.current_badge"))
  end
end
