%% Example by Gabriele Genovese, from the chorer repository:
%% https://github.com/gabrielegenovese/chorer/tree/master/examples
%% (original file: examples/pass/pass.erl)

-module(pass).
-export([main/0, a/1]).

a(D) ->
    receive
        D -> done;
        _ -> done
    end.

main() ->
    Data = hello,
    Proc = spawn(?MODULE, a, [Data]),
    send(Proc, Data).

send(P, D) ->
    P ! D.
