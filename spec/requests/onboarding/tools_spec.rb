require "rails_helper"

RSpec.describe "Onboarding · tools step", type: :request do
  def tools_step_project
    workspace = create(:workspace)
    project = create(:project, workspace: workspace)
    user = create(:user, :with_zero_workspaces)
    sign_in_as_owner_of(workspace, user: user)
    project.project_memberships.create!(user: user, role: "creator")
    project
  end

  # A second toggleable tool so the registry offers a real choice, with the
  # locale keys a fork must add for its own tools (Tool#name has no fallback;
  # spec/code_smells/project_tools_have_locale_keys_spec.rb is the gate).
  # The registry's own save/restore pattern is not active here, so undo it.
  def with_two_tools
    extra = ProjectTools::Registry.register(key: :extra, path_helper: :workspace_project_resources_path)
    I18n.backend.store_translations(:en, project_tools: { extra: { name: "Extra", description: "An extra tool." } })
    yield
  ensure
    ProjectTools::Registry.all.delete(extra)
  end

  it "renders the tools step when the registry offers more than one tool" do
    configure_onboarding
    tools_step_project

    with_two_tools do
      get new_onboarding_tools_path

      expect(response).to have_http_status(:ok)
    end
  end

  # #692: the stepper must name the screen you're on — this page rendered
  # current: :team (the NEXT screen) in a 3-step stepper with no Tools entry.
  it "marks Tools as the current step, between Project and Team" do
    configure_onboarding
    tools_step_project

    with_two_tools do
      get new_onboarding_tools_path

      doc = Nokogiri::HTML(response.body)
      current = doc.at_css("[aria-current='step']")
      current_step = current.ancestors("li").first || current.parent
      expect(current_step.text).to include(I18n.t("onboarding.steps.tools"))
      labels = doc.css("ol li, [data-slot='step']").map(&:text).join(" ")
      expect(labels).to include(I18n.t("onboarding.steps.team"))
    end
  end

  it "saves the selected tools and advances to the team step" do
    configure_onboarding
    project = tools_step_project

    with_two_tools do
      post onboarding_tools_path, params: { project: { enabled_tools: [ "docs" ] } }

      expect(project.reload.enabled_tools).to eq([ "docs" ])
      expect(response).to redirect_to(new_onboarding_team_path)
    end
  end

  it "project create skips the tools step when only one tool is toggleable" do
    configure_onboarding
    tools_step_project

    post onboarding_project_path, params: { project: { name: "Acme Website" } }

    expect(response).to redirect_to(new_onboarding_team_path)
  end

  it "project create routes through the tools step when >1 tool is toggleable" do
    configure_onboarding
    tools_step_project

    with_two_tools do
      post onboarding_project_path, params: { project: { name: "Acme Two" } }

      expect(response).to redirect_to(new_onboarding_tools_path)
    end
  end
end
