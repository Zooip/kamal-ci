# Affiche le script `run:` d'une étape du job deploy (utilisé par test/steps.sh).
#   ruby test/step_script.rb <workflow.yml> <nom de l'étape | début du nom suivi de « … »>
require "yaml"

workflow, name = ARGV.map { |a| a.dup.force_encoding(Encoding::UTF_8) }
steps = YAML.load_file(workflow, freeze: true).dig("jobs", "deploy", "steps")
step =
  if name.end_with?("…")
    steps.find { |s| s["name"].to_s.start_with?(name.delete_suffix("…")) }
  else
    steps.find { |s| s["name"] == name }
  end

abort "étape introuvable : #{name}" unless step
abort "étape sans run : #{name}" unless step["run"]
abort "expression ${{ }} dans le run de « #{name} » : la passer par env" if step["run"].include?("${{")
print step["run"]
