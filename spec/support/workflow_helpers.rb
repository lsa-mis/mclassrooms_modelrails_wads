# frozen_string_literal: true

require "yaml"

module WorkflowHelpers
  def load_workflow(file)
    YAML.safe_load_file(Rails.root.join(".github/workflows", file), aliases: true)
  end

  def workflow_triggers(workflow)
    workflow[true] || workflow["on"]
  end
end

RSpec.configure { |config| config.include WorkflowHelpers, file_path: %r{spec/ci/} }
