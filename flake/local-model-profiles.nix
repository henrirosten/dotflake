let
  gemma4Url = "https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/bfc15c382204943c3a8fff0c750b94ae2364d7a3";
  qwen4Url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/3260a77d6f04ad2a5b227b1915b6a1d148140fad/UD-Q4_K_M";
in
{
  laptop = {
    name = "Gemma-4-E4B-it";
    quant = "UD-Q4_K_XL";
    model = {
      name = "gemma-4-E4B-it-UD-Q4_K_XL.gguf";
      url = "${gemma4Url}/gemma-4-E4B-it-UD-Q4_K_XL.gguf";
      sha256 = "3cf61de12daa015ee0f7b68e7b7c541405bf220e1e942bad8b47cab827d7df80";
    };
    # Companion MTP draft model, passed via --model-draft by local-agent.nix
    # only (local-model-server.nix ignores this field).
    draftModel = {
      name = "mtp-gemma-4-E4B-it.gguf";
      url = "${gemma4Url}/mtp-gemma-4-E4B-it.gguf";
      sha256 = "b6a723115efa510d3b3215db1e26790dae84cd08c2134a764f3d194f1f0c3376";
    };
    # Later parts of a split GGUF, placed next to `model`.
    extraModelFiles = [ ];
    # Extra llama-server options. Bound the prompt cache so the service stays
    # within the ~9 GiB cap of a 12 GiB laptop VM (~7.8 GiB peak RSS measured).
    serverSettings = {
      spec-type = "draft-mtp";
      spec-draft-n-max = 2;
      cache-ram = 1024;
    };
    contextSize = 8192;
    maxTokens = 2048;
    # null leaves the inference thread count to llama-server.
    threads = null;
    threadsBatch = null;
    memoryMax = "75%";
    memorySwapMax = null;
    samplingParams = {
      temperature = 1.0;
      top_p = 0.95;
      top_k = 64;
      chat_template_kwargs.enable_thinking = false;
    };
  };

  # A 44 GiB guest leaves 6 GiB outside the 38 GiB model cap for the task and OS.
  nocturn = {
    name = "Qwen4-35B-A3B";
    quant = "UD-Q4_K_M";
    model = {
      name = "Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
      url = "${qwen4Url}/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
      sha256 = "d37d19099ff3c2eebc58c0bea9e0919fb4a1a4697d61e6081660762489b5f433";
    };
    draftModel = null;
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
      spec-draft-n-max = 3;
    };
    contextSize = 131072;
    maxTokens = 16384;
    threads = 8;
    threadsBatch = 16;
    memoryMax = "38G";
    memorySwapMax = 0;
    samplingParams = {
      temperature = 0.7;
      top_p = 0.8;
      top_k = 20;
      min_p = 0.0;
      presence_penalty = 1.5;
      chat_template_kwargs.enable_thinking = false;
    };
    hostPort = 18080;
    modelsDir = "/var/lib/llama-models";
  };
}
