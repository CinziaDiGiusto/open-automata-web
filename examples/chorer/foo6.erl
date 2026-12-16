%% Example by Gabriele Genovese, from the chorer repository:
%% https://github.com/gabrielegenovese/chorer/tree/master/examples
%% (original file: examples/test/foo6/foo6.erl)

-module(foo6).
-export([test/0, client_server/1, server/0, client_gen/2, client/1]).

test() ->
    client_server(5).

client_server(N) ->
    S = spawn(foo6, server, []),
    client_gen(S, N).

server() ->
    receive
        X -> X
    end,
    server().

client_gen(S, 1) ->
    spawn(foo6, client, [S]);
client_gen(S, N) ->
    spawn(foo6, client, [S]),
    client_gen(S, N - 1).

client(S) ->
    S ! hello.
