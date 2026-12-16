%% Example by Gabriele Genovese, from the chorer repository:
%% https://github.com/gabrielegenovese/chorer/tree/master/examples
%% (original file: examples/test/foo1/foo1.erl)

-module(foo1).
-export([test/0, b/0, c/1]).

test() ->
    B = spawn(foo1, b, []),
    C = spawn(foo1, c, [B]),
    B ! uno,
    C ! dos.

c(B) ->
    receive
        X -> B ! X
    end.

b() ->
    receive
        X -> X
    end.
