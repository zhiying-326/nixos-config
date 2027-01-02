{ pkgs, ... }:
let
  # 按原 nvim-pack-lock.json 部署时的 commit 钉死插件版本；改版本改这里
  # 的 rev/hash 后 nh os switch 即可（不再有运行时 vim.pack 拉取/更新）。
  # 主题插件 catppuccin-nvim 直接用 nixpkgs 的包。
  mkPlugin =
    {
      pname,
      version ? "unstable",
      owner,
      repo,
      rev,
      hash,
      extra ? { },
    }:
    pkgs.vimUtils.buildVimPlugin (
      {
        inherit pname version;
        src = pkgs.fetchFromGitHub {
          inherit
            owner
            repo
            rev
            hash
            ;
        };
      }
      // extra
    );

  nvimTreesitter = mkPlugin {
    pname = "nvim-treesitter";
    owner = "nvim-treesitter";
    repo = "nvim-treesitter";
    rev = "1285aae97d646781e5993b751d30ec546a27da9a";
    hash = "sha256-JR+CfRjU4hRIvTeJso81UbNNlblgiv6xCZ0+sEF0US0=";
  };

  # treesitter parser 直接用 nixpkgs 的 tree-sitter-grammars（Hydra 二进制
  # 缓存构建，不在本机编译）；按 Neovim 的 runtime 目录布局聚合：
  #   parser/<lang>.so          ← tree-sitter-grammars.<lang>/parser
  #   queries/<lang>/*.scm      ← pinned nvim-treesitter 的 runtime/queries
  # 新增语言：在 tsParsers 里加一行、tsQueryDirs 里补上查询目录（多数与
  # parser 同名；js 家族还需要 ecma/jsx/html_tags，这些只提供 queries）。
  tsParsers = {
    bash = pkgs.tree-sitter-grammars.tree-sitter-bash;
    c = pkgs.tree-sitter-grammars.tree-sitter-c;
    css = pkgs.tree-sitter-grammars.tree-sitter-css;
    html = pkgs.tree-sitter-grammars.tree-sitter-html;
    javascript = pkgs.tree-sitter-grammars.tree-sitter-javascript;
    json = pkgs.tree-sitter-grammars.tree-sitter-json;
    lua = pkgs.tree-sitter-grammars.tree-sitter-lua;
    markdown = pkgs.tree-sitter-grammars.tree-sitter-markdown;
    markdown_inline = pkgs.tree-sitter-grammars.tree-sitter-markdown-inline;
    nix = pkgs.tree-sitter-grammars.tree-sitter-nix;
    python = pkgs.tree-sitter-grammars.tree-sitter-python;
    rust = pkgs.tree-sitter-grammars.tree-sitter-rust;
    toml = pkgs.tree-sitter-grammars.tree-sitter-toml;
    tsx = pkgs.tree-sitter-grammars.tree-sitter-tsx;
    typescript = pkgs.tree-sitter-grammars.tree-sitter-typescript;
    yaml = pkgs.tree-sitter-grammars.tree-sitter-yaml;
  };
  tsQueryDirs = [
    "bash"
    "c"
    "css"
    "ecma"
    "html"
    "html_tags"
    "javascript"
    "json"
    "jsx"
    "lua"
    "markdown"
    "markdown_inline"
    "nix"
    "python"
    "rust"
    "toml"
    "tsx"
    "typescript"
    "yaml"
  ];
  nvimTreesitterParsers = pkgs.runCommand "nvim-treesitter-parsers" { } ''
    mkdir -p $out/parser $out/queries
    ${pkgs.lib.concatStringsSep "\n" (
      pkgs.lib.mapAttrsToList (lang: pkg: "ln -s ${pkg}/parser $out/parser/${lang}.so") tsParsers
    )}
    ${pkgs.lib.concatStringsSep "\n" (
      map (lang: "ln -s ${nvimTreesitter}/runtime/queries/${lang} $out/queries/${lang}") tsQueryDirs
    )}
  '';
in
{
  # Neovim 由 Home Manager 的 programs.neovim 模块启用/包装（装在
  # home-manager-path，不再放系统 environment.systemPackages）。
  # 配置：init.lua 走模块的 initLua，lua/config/*.lua 由 xdg.configFile
  # 只读链接进 store。插件全部由模块的 plugins 安装到
  # ~/.local/share/nvim/site/pack/hm（Nix store 只读）。
  # treesitter parser/queries 也全在 Nix store（见上面的
  # nvimTreesitterParsers），运行时不编译、不联网下载。
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    initLua = builtins.readFile ../files/nvim/init.lua;
    plugins = [
      pkgs.vimPlugins.catppuccin-nvim
      nvimTreesitter
      nvimTreesitterParsers
      (mkPlugin {
        pname = "nvim-web-devicons";
        owner = "nvim-tree";
        repo = "nvim-web-devicons";
        rev = "1058ecdb7f3b6395dd464b02581ee0e4b1ff44d9";
        hash = "sha256-By7NEmmhoHQwFdvKqqC2oSc90PKl4Bk8lRh69+3TP8U=";
      })
      (mkPlugin {
        pname = "fzf-lua";
        owner = "ibhagwan";
        repo = "fzf-lua";
        rev = "eabc3960f3b6748f4d799ab7d5774538b5150f4c";
        hash = "sha256-r11aJsR1MDV0RE0QKdodN4hekqGQUuG3GvnIhNIg/bs=";
        # 这些模块在无插件运行环境的构建期 require check 里会失败
        # （spawn/rpc/types/win_spawn），nixpkgs 同款包也跳过它们。
        extra.nvimSkipModules = [
          "fzf-lua.spawn"
          "fzf-lua.rpc"
          "fzf-lua.types"
          "fzf-lua.win_spawn"
        ];
      })
      (mkPlugin {
        pname = "which-key.nvim";
        owner = "folke";
        repo = "which-key.nvim";
        rev = "3aab2147e74890957785941f0c1ad87d0a44c15a";
        hash = "sha256-rKaYnXM4gRkkF/+xIFm2oCZwtAU6CeTdRWU93N+Jmbc=";
        # lua/which-key/docs.lua 是开发者脚本（依赖 lazy.nvim 的 lazy.docs），
        # 不参与运行时 require；跳过它的 require check。
        extra.nvimSkipModules = [ "which-key.docs" ];
      })
      (mkPlugin {
        pname = "lualine.nvim";
        owner = "nvim-lualine";
        repo = "lualine.nvim";
        rev = "221ce6b2d999187044529f49da6554a92f740a96";
        hash = "sha256-6PjGu30Ed4/e/HQ3mIFQuUOxcCiti/71jjlMsjN7EoA=";
      })
    ];
  };

  # Neovim Lua 配置；配色用静态 Catppuccin Mocha（catppuccin-nvim，
  # 见 files/nvim/lua/config/plugins.lua），不跟 Noctalia 同步。
  xdg.configFile = {
    "nvim/lua/config/options.lua".source = ../files/nvim/lua/config/options.lua;
    "nvim/lua/config/keymaps.lua".source = ../files/nvim/lua/config/keymaps.lua;
    "nvim/lua/config/plugins.lua".source = ../files/nvim/lua/config/plugins.lua;
  };
}
