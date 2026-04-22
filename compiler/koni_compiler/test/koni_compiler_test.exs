defmodule KoniCompilerTest do
  use ExUnit.Case
  doctest KoniCompiler

  test "greets the world" do
    assert KoniCompiler.hello() == :world
  end
end
