defmodule NdrRescue.Conversations.PhoneHash do
  @moduledoc """
  HMAC phone hash for customer-level STOP suppression.

  Wraps `NdrRescue.Pii.hash_phone/2`; the pepper comes from the environment
  (`PHONE_HASH_PEPPER`) with a dev/eval default. Never stores or returns the
  raw input.
  """

  alias NdrRescue.Pii

  @fallback_ref "unknown-ref"

  @spec hash(String.t() | nil) :: String.t()
  def hash(ref) when is_binary(ref) and ref != "" do
    pepper = System.get_env("PHONE_HASH_PEPPER") || "eval-pepper"

    case Pii.hash_phone(ref, pepper) do
      {:ok, digest} ->
        digest

      {:error, _} ->
        :crypto.hash(:sha256, "pepper:" <> pepper <> ":ref:" <> ref)
        |> Base.encode16(case: :lower)
    end
  end

  def hash(_), do: hash(@fallback_ref)
end
