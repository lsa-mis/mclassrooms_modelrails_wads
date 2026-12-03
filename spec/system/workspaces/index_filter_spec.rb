require "rails_helper"

# The workspaces index renders a user's own memberships in full; the client-side
# filter (workspace_filter_controller.js) hides non-matching rows in the
# "Other workspaces" list without a server round-trip.
RSpec.describe "Workspaces index client-side filter", type: :system do
  def sign_in_with_filterable_workspaces
    user = create(:user)
    # The most recent workspace is the pinned row outside the filter, so these
    # eight land in the filterable list (the filter renders from eight).
    create(:membership, :owner, user: user,
           workspace: create(:workspace, name: "Zzz Current"), last_accessed_at: Time.current)
    %w[Apple Banana Cherry Date Elderberry Fig Grape Kiwi].each do |name|
      create(:membership, :owner, user: user, workspace: create(:workspace, name: name))
    end

    sign_in_via_form(user)
  end

  it "hides non-matching rows as you type into the filter" do
    sign_in_with_filterable_workspaces
    visit workspaces_path

    filter = I18n.t("workspaces.index.filter.label")
    expect(page).to have_text("Apple")
    expect(page).to have_text("Banana")

    fill_in filter, with: "apple"

    expect(page).to have_text("Apple")
    expect(page).to have_no_text("Banana")
    expect(page).to have_no_text(I18n.t("workspaces.index.filter.empty"))
  end

  it "reveals the empty message when nothing matches" do
    sign_in_with_filterable_workspaces
    visit workspaces_path

    fill_in I18n.t("workspaces.index.filter.label"), with: "no-such-workspace"

    expect(page).to have_text(I18n.t("workspaces.index.filter.empty"))
    expect(page).to have_no_text("Apple")
  end
end
