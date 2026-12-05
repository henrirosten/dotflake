let
  laptop = {
    name = "Qwen3.5-4B";
    quant = "Q5_K_M";
    model = {
      name = "Qwen3.5-4B-Q5_K_M.gguf";
      url = "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q5_K_M.gguf";
      sha256 = "8814232b85594dcd46c50e5b8b29324a7efe9e746edbe8a3d1df3d3fce7aad39";
    };
    # Later parts of a split GGUF, placed next to `model`.
    extraModelFiles = [ ];
    # Extra llama-server options.
    serverSettings = { };
    contextSize = 8192;
    maxTokens = 2048;
    # null leaves the inference thread count to llama-server.
    threads = null;
    threadsBatch = null;
    memoryMax = "75%";
    memorySwapMax = null;
    samplingParams = {
      temperature = 0.7;
      top_p = 0.8;
      top_k = 20;
      presence_penalty = 1.5;
      chat_template_kwargs.enable_thinking = false;
    };
  };

  qwen4Url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/85a51187d937d87d799be9a10fa30732ee31432c/UD-Q4_K_M";
in
{
  inherit laptop;
  # A 44 GiB guest leaves 6 GiB outside the 38 GiB model cap for the task and OS.
  nocturn = laptop // {
    name = "Qwen4-35B-A3B";
    quant = "UD-Q4_K_M";
    model = {
      name = "Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
      url = "${qwen4Url}/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
      sha256 = "e726deb276e49404c7f4c9f9b095755f658504fc7a2debd81c23f50be45f7d76";
    };
    # The second part is the n-gram embedding table (engram).
    extraModelFiles = [
      {
        name = "Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf";
        url = "${qwen4Url}/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf";
        sha256 = "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4";
      }
    ];
    serverSettings = {
      # Read the engram from disk on demand instead of holding it in RAM.
      load-mode = "mmap";
      lazy-mode = "on";
      override-tensor = "per_layer_token_embd=CPU";
      # Draft with the built-in multi-token prediction head.
      spec-type = "draft-mtp";
      spec-draft-n-max = 2;
    };
    contextSize = 32768;
    maxTokens = 8192;
    threads = 8;
    threadsBatch = 16;
    memoryMax = "38G";
    memorySwapMax = 0;
    samplingParams = laptop.samplingParams // {
      min_p = 0.0;
    };
    hostPort = 18080;
    modelsDir = "/var/lib/llama-models";
  };
}
