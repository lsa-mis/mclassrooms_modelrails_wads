require "rails_helper"

RSpec.describe WorkspaceNavHelper, type: :helper do
  def stub_route(controller_path, action_name)
    allow(helper.controller).to receive(:controller_path).and_return(controller_path)
    allow(helper.controller).to receive(:action_name).and_return(action_name)
  end

  # A helper spec has no request for current_page? to read, so it is stubbed.
  def view_as(user, in_workspace:)
    allow(Current).to receive_messages(user: user, workspace: in_workspace)
    allow(helper).to receive(:current_page?).and_return(false)
  end

  # Needs a viewer: the Settings item derives from the policy-gated sub-nav (#1153).
  def view_new_workspace_as_owner(**attributes)
    workspace = create(:workspace, **attributes)
    owner = create(:user)
    workspace.memberships.create!(user: owner, role: Role.system_default!("owner"))
    view_as(owner, in_workspace: workspace)
  end

  def settings_item
    helper.workspace_shell_nav_items.find { |i| i[:label] == I18n.t("workspaces.sidebar.settings") }
  end

  describe "#current_workspace_section" do
    it "is :settings on the workspace Profile edit page" do
      stub_route("workspaces", "edit")

      expect(helper.current_workspace_section).to eq(:settings)
    end

    it "is :settings on the logo picker hub, which the Profile page loads" do
      stub_route("workspaces/logos", "show")

      expect(helper.current_workspace_section).to eq(:settings)
    end

    it "is :settings on the members controller" do
      stub_route("workspaces/members", "index")

      expect(helper.current_workspace_section).to eq(:settings)
    end

    it "is :settings on the invitations controller" do
      stub_route("workspaces/invitations", "new")

      expect(helper.current_workspace_section).to eq(:settings)
    end

    it "is :settings on the workspace settings controller" do
      stub_route("workspaces/settings", "edit")

      expect(helper.current_workspace_section).to eq(:settings)
    end

    it "is nil on the workspace Overview (workspaces#show)" do
      stub_route("workspaces", "show")

      expect(helper.current_workspace_section).to be_nil
    end

    it "is nil on Projects" do
      stub_route("workspaces/projects", "index")

      expect(helper.current_workspace_section).to be_nil
    end
  end

  describe "#workspace_shell_nav_items Settings active state" do
    it "marks Settings active when in the settings section" do
      view_new_workspace_as_owner
      stub_route("workspaces", "edit")

      settings = settings_item

      expect(settings[:active]).to be(true)
    end

    it "marks Settings inactive on the Overview" do
      view_new_workspace_as_owner
      stub_route("workspaces", "show")

      settings = settings_item

      expect(settings[:active]).to be(false)
    end
  end

  describe "#workspace_shell_nav_items" do
    # Settings leads to the first sub-nav item this user can open (#1153).
    context "the Settings destination follows what the role can actually open" do
      def settings_item_for(permissions)
        role = Role.create!(name: "Probe #{SecureRandom.hex(3)}", slug: "probe-#{SecureRandom.hex(3)}",
                            workspace_id: nil, permissions: permissions)
        workspace = create(:workspace, personal: false)
        member = create(:user)
        workspace.memberships.create!(user: member, role: role)
        view_as(member, in_workspace: workspace)

        [ workspace, settings_item ]
      end

      it "sends a role that can manage settings to the Profile page" do
        workspace, item = settings_item_for(manage_settings: true, manage_members: true)

        expect(item[:href]).to eq(edit_workspace_path(workspace))
      end

      it "sends a Member, who cannot open Profile, to the members list instead" do
        workspace, item = settings_item_for(manage_projects: true)

        expect(item[:href]).to eq(workspace_members_path(workspace)),
          "a Member's only route into settings was a link to a page they are refused"
      end

      # A Viewer keeps Settings: MembershipPolicy#index? admits any member. Dropped only
      # when the sub-nav is empty, for a fork that tightens that policy.
      it "still offers a permission-less role the members list" do
        workspace, item = settings_item_for({})

        expect(item).not_to be_nil
        expect(item[:href]).to eq(workspace_members_path(workspace))
      end
    end

    # One workspace, one shape: personal and org workspaces get the same items.
    it "gives a personal workspace the same items as an org" do
      viewer = create(:user)
      personal = create(:workspace, personal: true)
      org = create(:workspace, personal: false)
      [ personal, org ].each { |w| w.memberships.create!(user: viewer, role: Role.system_default!("owner")) }

      view_as(viewer, in_workspace: personal)
      personal_labels = helper.workspace_shell_nav_items.map { |i| i[:label] }
      view_as(viewer, in_workspace: org)
      org_labels = helper.workspace_shell_nav_items.map { |i| i[:label] }

      expect(personal_labels).to eq(org_labels)
      expect(personal_labels).to include(I18n.t("workspaces.sidebar.settings"))
    end

    it "includes Settings (active: false) for an org workspace (3 items)" do
      view_new_workspace_as_owner(personal: false)

      items = helper.workspace_shell_nav_items

      expect(items.map { |i| i[:label] }).to include(I18n.t("workspaces.sidebar.settings"))
      expect(items.last[:active]).to be(false)
    end
  end
end
