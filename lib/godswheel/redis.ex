defmodule GodsWheel.Redis do
  @moduledoc """
  Small Redis command boundary for shared Godswheel state.
  """
  def command(command, opts \\ []), do: Redix.command(__MODULE__, command, opts)
  def pipeline(commands, opts \\ []), do: Redix.pipeline(__MODULE__, commands, opts)
end
