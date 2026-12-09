# frozen_string_literal: true

# The Ruby arm's Rack entry point for an HTTP origin server (`upstream` model).
#
# The same `App` object `attach.rb` serves over the worker channel, served here over HTTP by
# whatever Rack server `scripts/run.sh` started — Puma, or the sweep's winner. Nothing in
# `app.rb` knows which of the two is running it, which is the point: the attach↔upstream pair
# differs in the model, not in the application.
#
#     bundle exec puma -w 8 -b tcp://127.0.0.1:19001 config.ru

require_relative 'app'

# `App.freeze` runs the route block's compilation and then makes the class immutable, which is
# what Roda's own deployment guidance recommends and what a forking server needs: every worker
# inherits the same compiled tree.
App.freeze

run App
