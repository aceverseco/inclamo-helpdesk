# frozen_string_literal: true

# The process may be killed at any moment. Here the code stops before each line
# of ours that it comes to, in turn, with whatever was committed until then.
module StopAnywhere
  # No error: nothing in the code may take it for one and go on.
  Killed = Class.new(Exception) # rubocop:disable Lint/InheritException

  # The methods of a class that are written in the same file as `one` of them,
  # without its attributes: those have no lines.
  def methods_beside(model, one)
    file = model.instance_method(one).source_location.first
    all = (model.instance_methods(false) + model.private_instance_methods(false)).map { |name| model.instance_method(name) }
    all.select { |method| method.source_location&.first == file && RubyVM::InstructionSequence.of(method) }
  end

  # Runs the block up to the given step, a line of one of `methods` that is come
  # to; answers the steps there were.
  def up_to(stop = nil, methods: traced)
    steps = []
    traces = methods.map do |method|
      trace = TracePoint.new(:line) do |point|
        steps << "#{File.basename(point.path)}:#{point.lineno}"
        raise Killed if steps.size == stop
      end
      trace.enable(target: method)
      trace
    end
    yield
    steps
  rescue Killed
    steps
  ensure
    traces.each(&:disable)
  end

  # The numbers of the steps at which each line is come to for the first time,
  # or for the last.
  def stops(steps, last:)
    numbered = steps.each.with_index(1).to_a
    (last ? numbered.reverse : numbered).uniq(&:first).map(&:last)
  end

  # Not joinable: what the code writes in a transaction is undone with it.
  def in_a_world_of_its_own
    ActiveRecord::Base.transaction(requires_new: true, joinable: false) do
      yield
      raise ActiveRecord::Rollback
    end
  end
end
