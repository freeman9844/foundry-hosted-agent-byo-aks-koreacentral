import os
from datetime import datetime, timedelta, timezone

from agent_framework import Agent, tool
from agent_framework.openai import OpenAIChatCompletionClient
from agent_framework_foundry_hosting import ResponsesHostServer
from azure.identity.aio import DefaultAzureCredential

KST = timezone(timedelta(hours=9), "KST")


@tool(approval_mode="never_require")
def get_seoul_time() -> str:
    """Return the current date and time in Seoul, Korea (KST, UTC+9)."""
    return datetime.now(KST).strftime("%Y-%m-%d %H:%M:%S KST")


def main() -> None:
    # The platform injects FOUNDRY_PROJECT_ENDPOINT; the model endpoint is the account root + /openai/v1/.
    project_endpoint = os.environ["FOUNDRY_PROJECT_ENDPOINT"]
    account_endpoint = project_endpoint.split("/api/projects/")[0]
    credential = DefaultAzureCredential()

    async def token_provider() -> str:
        token = await credential.get_token("https://cognitiveservices.azure.com/.default")
        return token.token

    client = OpenAIChatCompletionClient(
        model=os.environ["AZURE_AI_MODEL_DEPLOYMENT_NAME"],
        base_url=f"{account_endpoint}/openai/v1/",
        api_key=token_provider,
    )

    agent = Agent(
        client=client,
        instructions=(
            "You are a brief assistant. When the user asks about the current date or time "
            "in Seoul or Korea, call get_seoul_time and answer with its result."
        ),
        tools=[get_seoul_time],
    )

    ResponsesHostServer(agent).run()


if __name__ == "__main__":
    main()
