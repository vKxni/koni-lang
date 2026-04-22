#!/usr/bin/env escript
%%! -noshell

main([ProgramFile]) ->
    application:ensure_all_started(inets),
    case file:consult(ProgramFile) of
        {ok, [Program]} ->
            case run(Program) of
                {ok, void} ->
                    ok;
                {ok, Value} ->
                    print_value(Value),
                    ok;
                {error, Reason} ->
                    io:format(standard_error, "runtime error: ~p~n", [Reason]),
                    halt(1)
            end;
        {error, Reason} ->
            io:format(standard_error, "failed to load program: ~p~n", [Reason]),
            halt(1)
    end;
main(_) ->
    io:format(standard_error, "usage: escript koni_runtime.escript <program.term>~n", []),
    halt(1).

run(Program) ->
    Functions = maps:get(functions, Program),
    call_function("main", [], Program, Functions).

call_function(Name, Args, Program, Functions) ->
    Function = maps:get(Name, Functions),
    Params = maps:get(params, Function),
    Env = bind_params(Params, Args, #{}),
    case eval_statements(maps:get(body, Function), Env, Program) of
        {return, Value, _Env1} -> {ok, Value};
        {ok, _Env1} -> {ok, void};
        {error, Reason} -> {error, Reason}
    end.

bind_params([], [], Env) ->
    Env;
bind_params([Param | RestParams], [Arg | RestArgs], Env) ->
    Name = maps:get(name, Param),
    bind_params(RestParams, RestArgs, maps:put(Name, Arg, Env)).

eval_statements([], Env, _Program) ->
    {ok, Env};
eval_statements([Statement | Rest], Env, Program) ->
    case eval_statement(Statement, Env, Program) of
        {ok, NextEnv} ->
            eval_statements(Rest, NextEnv, Program);
        {return, Value, NextEnv} ->
            {return, Value, NextEnv};
        {error, Reason} ->
            {error, Reason}
    end.

eval_statement(#{kind := let_stmt, name := Name, value := ValueExpr}, Env, Program) ->
    case eval_expr(ValueExpr, Env, Program) of
        {ok, Value} -> {ok, maps:put(Name, Value, Env)};
        Error -> Error
    end;
eval_statement(#{kind := assign, target := Target, value := ValueExpr}, Env, Program) ->
    case eval_expr(ValueExpr, Env, Program) of
        {ok, Value} -> assign_target(Target, Value, Env);
        Error -> Error
    end;
eval_statement(#{kind := if_stmt, condition := Cond, then_body := Then, else_body := Else}, Env, Program) ->
    case eval_expr(Cond, Env, Program) of
        {ok, true} -> eval_statements(Then, Env, Program);
        {ok, false} -> eval_statements(Else, Env, Program);
        {ok, Other} -> {error, {invalid_condition, Other}};
        Error -> Error
    end;
eval_statement(#{kind := while_stmt, condition := Cond, body := Body}, Env, Program) ->
    eval_while(Cond, Body, Env, Program);
eval_statement(#{kind := return_stmt, value := Expr}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} -> {return, Value, Env};
        Error -> Error
    end;
eval_statement(#{kind := expr_stmt, value := Expr}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, _Value} -> {ok, Env};
        Error -> Error
    end.

eval_while(Cond, Body, Env, Program) ->
    case eval_expr(Cond, Env, Program) of
        {ok, true} ->
            case eval_statements(Body, Env, Program) of
                {ok, NextEnv} -> eval_while(Cond, Body, NextEnv, Program);
                {return, Value, NextEnv} -> {return, Value, NextEnv};
                {error, Reason} -> {error, Reason}
            end;
        {ok, false} ->
            {ok, Env};
        {ok, Other} ->
            {error, {invalid_condition, Other}};
        Error ->
            Error
    end.

assign_target(#{kind := variable, name := Name}, Value, Env) ->
    {ok, maps:put(Name, Value, Env)};
assign_target(#{kind := field, variable := Variable, field := Field}, Value, Env) ->
    case maps:find(Variable, Env) of
        {ok, Record = #{fields := Fields}} ->
            Updated = Record#{fields := maps:put(Field, Value, Fields)},
            {ok, maps:put(Variable, Updated, Env)};
        error ->
            {error, {unknown_variable, Variable}}
    end.

eval_expr(#{kind := int, value := Value}, _Env, _Program) ->
    {ok, Value};
eval_expr(#{kind := float, value := Value}, _Env, _Program) ->
    {ok, Value};
eval_expr(#{kind := bool, value := Value}, _Env, _Program) ->
    {ok, Value};
eval_expr(#{kind := string, value := Value}, _Env, _Program) ->
    {ok, Value};
eval_expr(#{kind := null}, _Env, _Program) ->
    {ok, null};
eval_expr(#{kind := variable, name := Name}, Env, _Program) ->
    case maps:find(Name, Env) of
        {ok, Value} -> {ok, Value};
        error -> {error, {unknown_variable, Name}}
    end;
eval_expr(#{kind := list, items := Items}, Env, Program) ->
    eval_list(Items, Env, Program, []);
eval_expr(#{kind := record_literal, name := Name, fields := Fields}, Env, Program) ->
    case eval_field_map(maps:to_list(Fields), Env, Program, #{}) of
        {ok, Values} -> {ok, #{record_name => Name, fields => Values}};
        Error -> Error
    end;
eval_expr(#{kind := field_access, expr := Expr, field := Field}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, #{fields := Fields}} ->
            case maps:find(Field, Fields) of
                {ok, Value} -> {ok, Value};
                error -> {error, {unknown_field, Field}}
            end;
        {ok, Other} -> {error, {not_a_record, Other}};
        Error -> Error
    end;
eval_expr(#{kind := unary, op := negate, expr := Expr}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} when is_number(Value) -> {ok, -Value};
        {ok, Other} -> {error, {invalid_unary, negate, Other}};
        Error -> Error
    end;
eval_expr(#{kind := unary, op := not_op, expr := Expr}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} when is_boolean(Value) -> {ok, not Value};
        {ok, Other} -> {error, {invalid_unary, not_op, Other}};
        Error -> Error
    end;
eval_expr(#{kind := binary, left := Left, op := Op, right := Right}, Env, Program) ->
    eval_binary(Op, Left, Right, Env, Program);
eval_expr(#{kind := call, callee := Name, args := Args}, Env, Program) ->
    eval_call(Name, Args, Env, Program);
eval_expr(#{kind := index, expr := Expr, index := Idx}, Env, Program) ->
    case eval_expr(Expr, Env, Program) of
        {ok, List} when is_list(List) ->
            case eval_expr(Idx, Env, Program) of
                {ok, I} when is_integer(I) ->
                    {ok, lists:nth(I + 1, List)};
                {ok, Other} -> {error, {invalid_index, Other}};
                Error -> Error
            end;
        {ok, Other} -> {error, {not_indexable, Other}};
        Error -> Error
    end.

eval_list([], _Env, _Program, Acc) ->
    {ok, lists:reverse(Acc)};
eval_list([Expr | Rest], Env, Program, Acc) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} -> eval_list(Rest, Env, Program, [Value | Acc]);
        Error -> Error
    end.

eval_field_map([], _Env, _Program, Acc) ->
    {ok, Acc};
eval_field_map([{Key, Expr} | Rest], Env, Program, Acc) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} -> eval_field_map(Rest, Env, Program, maps:put(Key, Value, Acc));
        Error -> Error
    end.

eval_binary(Op, LeftExpr, RightExpr, Env, Program) ->
    case eval_expr(LeftExpr, Env, Program) of
        {ok, Left} ->
            case eval_expr(RightExpr, Env, Program) of
                {ok, Right} -> apply_binary(Op, Left, Right);
                Error -> Error
            end;
        Error -> Error
    end.

apply_binary(add, L, R) when is_number(L), is_number(R) -> {ok, L + R};
apply_binary(subtract, L, R) when is_number(L), is_number(R) -> {ok, L - R};
apply_binary(multiply, L, R) when is_number(L), is_number(R) -> {ok, L * R};
apply_binary(divide, L, R) when is_number(L), is_number(R), R =/= 0 -> {ok, L div R};
apply_binary(modulo, L, R) when is_integer(L), is_integer(R), R =/= 0 -> {ok, L rem R};
apply_binary(concat, L, R) when is_list(L), is_list(R) -> {ok, L ++ R};
apply_binary(equal, L, R) -> {ok, L =:= R};
apply_binary(not_equal, L, R) -> {ok, L =/= R};
apply_binary(less, L, R) when is_number(L), is_number(R) -> {ok, L < R};
apply_binary(less_equal, L, R) when is_number(L), is_number(R) -> {ok, L =< R};
apply_binary(greater, L, R) when is_number(L), is_number(R) -> {ok, L > R};
apply_binary(greater_equal, L, R) when is_number(L), is_number(R) -> {ok, L >= R};
apply_binary(and_op, L, R) when is_boolean(L), is_boolean(R) -> {ok, L andalso R};
apply_binary(or_op, L, R) when is_boolean(L), is_boolean(R) -> {ok, L orelse R};
apply_binary(Op, L, R) -> {error, {invalid_binary, Op, L, R}}.

eval_call("print", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Value]} ->
            print_value(Value),
            {ok, void};
        {ok, Values} ->
            {error, {invalid_arity, print, Values}};
        Error -> Error
    end;
eval_call("println", Args, Env, Program) ->
    eval_call("print", Args, Env, Program);
eval_call("len", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Value]} when is_list(Value) -> {ok, length(Value)};
        {ok, [Value]} -> {error, {invalid_len_arg, Value}};
        {ok, Values} -> {error, {invalid_arity, len, Values}};
        Error -> Error
    end;
eval_call("to_string", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Value]} -> {ok, lists:flatten(io_lib:format("~p", [Value]))};
        Error -> Error
    end;
eval_call("to_int", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Value]} when is_list(Value) ->
            try {ok, list_to_integer(Value)}
            catch _:_ -> {error, {invalid_to_int, Value}}
            end;
        {ok, [Value]} when is_integer(Value) -> {ok, Value};
        Error -> Error
    end;
eval_call("http_get", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Url]} -> http_get(Url);
        {ok, Values} -> {error, {invalid_arity, http_get, Values}};
        Error -> Error
    end;
eval_call("http_post", Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, [Url, Body]} -> http_post(Url, Body);
        {ok, Values} -> {error, {invalid_arity, http_post, Values}};
        Error -> Error
    end;
eval_call(Name, Args, Env, Program) ->
    case eval_args(Args, Env, Program, []) of
        {ok, Values} ->
            Functions = maps:get(functions, Program),
            case call_user_function(Name, Values, Program, Functions) of
                {ok, Value} -> {ok, Value};
                Error -> Error
            end;
        Error -> Error
    end.

call_user_function(Name, Args, Program, Functions) ->
    case maps:find(Name, Functions) of
        {ok, Function} ->
            Params = maps:get(params, Function),
            case length(Params) =:= length(Args) of
                true ->
                    Env = bind_params(Params, Args, #{}),
                    case eval_statements(maps:get(body, Function), Env, Program) of
                        {return, Value, _Env1} -> {ok, Value};
                        {ok, _Env1} -> {ok, void};
                        Error -> Error
                    end;
                false ->
                    {error, {invalid_arity, Name, Args}}
            end;
        error ->
            {error, {unknown_function, Name}}
    end.

eval_args([], _Env, _Program, Acc) ->
    {ok, lists:reverse(Acc)};
eval_args([Expr | Rest], Env, Program, Acc) ->
    case eval_expr(Expr, Env, Program) of
        {ok, Value} -> eval_args(Rest, Env, Program, [Value | Acc]);
        Error -> Error
    end.

http_get(Url) when is_list(Url) ->
    case httpc:request(get, {Url, []}, [{timeout, 10000}], []) of
        {ok, {{_Version, Status, _Reason}, _Headers, Body}} ->
            BodyStr = lists:flatten(io_lib:format("~s", [Body])),
            {ok, #{record_name => "HttpResponse", fields => #{"status" => Status, "body" => BodyStr}}};
        {error, Reason} -> {error, {http_get_failed, Reason}}
    end;
http_get(Url) ->
    {error, {invalid_url, Url}}.

http_post(Url, ReqBody) when is_list(Url), is_list(ReqBody) ->
    Request = {Url, [], "application/json", ReqBody},
    case httpc:request(post, Request, [{timeout, 10000}], []) of
        {ok, {{_Version, Status, _Reason}, _Headers, RespBody}} ->
            BodyStr = lists:flatten(io_lib:format("~s", [RespBody])),
            {ok, #{record_name => "HttpResponse", fields => #{"status" => Status, "body" => BodyStr}}};
        {error, Reason} -> {error, {http_post_failed, Reason}}
    end;
http_post(Url, Body) ->
    {error, {invalid_http_post_args, Url, Body}}.

print_value(null) ->
    io:format("null~n");
print_value(void) ->
    ok;
print_value(Value) when is_list(Value) ->
    case io_lib:printable_unicode_list(Value) of
        true -> io:format("~s~n", [Value]);
        false -> io:format("~p~n", [Value])
    end;
print_value(Value) when is_boolean(Value) ->
    io:format("~p~n", [Value]);
print_value(Value) when is_integer(Value) ->
    io:format("~B~n", [Value]);
print_value(Value) when is_float(Value) ->
    io:format("~f~n", [Value]);
print_value(#{record_name := Name, fields := Fields}) ->
    io:format("~s { ", [Name]),
    maps:foreach(fun(K, V) -> io:format("~s: ~p ", [K, V]) end, Fields),
    io:format("}~n");
print_value(Value) ->
    io:format("~p~n", [Value]).
