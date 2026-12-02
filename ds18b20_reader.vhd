library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ds18b20_reader is
    port (
        clock             : in    std_logic;
        reset             : in    std_logic;
        dq                : inout std_logic;
        temperatura_bruta : out   signed(15 downto 0);
        valido            : out   std_logic;
        erro              : out   std_logic
    );
end entity;

architecture rtl of ds18b20_reader is

    constant TEMPO_CONVERSAO_US : positive := 200000;
    constant TEMPO_RETENTATIVA_US : positive := 200000;

    type tipo_estado is (
        VERIFICAR_BARRAMENTO,
        RESET_BAIXO,
        PRESENCA,
        FIM_RESET,
        INICIO_ESCRITA,
        ESCRITA_BAIXO,
        FIM_ESCRITA,
        AGUARDAR_CONVERSAO,
        INICIO_LEITURA,
        LEITURA_BAIXO,
        AMOSTRAR_LEITURA,
        FIM_LEITURA,
        FALHA
    );

    type tipo_operacao is (CONFIGURAR_SENSOR, CONVERTER, LER);
    signal estado : tipo_estado;
    signal operacao : tipo_operacao;

    signal divisor      : integer range 0 to 49;
    signal temporizador : integer range 0 to TEMPO_CONVERSAO_US - 1;

    signal forcar_nivel_baixo : std_logic;
    signal dq_metaestavel     : std_logic;
    signal dq_sincronizado    : std_logic;

    signal comandos : std_logic_vector(39 downto 0);
    signal dados    : std_logic_vector(15 downto 0);
    signal temperatura_recebida : signed(15 downto 0);

    signal indice_bit : integer range 0 to 39;
    signal ultimo_bit_comando : integer range 15 to 39;

begin

    dq <= '0' when forcar_nivel_baixo = '1' else 'Z';

    with operacao select comandos <=
        x"3F00004ECC" when CONFIGURAR_SENSOR,
        x"00000044CC" when CONVERTER,
        x"000000BECC" when LER;

    ultimo_bit_comando <= 39 when operacao = CONFIGURAR_SENSOR else 15;

    temperatura_recebida <= signed(dados(15 downto 2) & "00");

    process(clock)
    begin
        if rising_edge(clock) then
            if reset = '1' then
                dq_metaestavel  <= '1';
                dq_sincronizado <= '1';
            else
                dq_metaestavel  <= to_x01(dq);
                dq_sincronizado <= dq_metaestavel;
            end if;
        end if;
    end process;

    process(clock)
    begin
        if rising_edge(clock) then

            if reset = '1' then

                estado <= VERIFICAR_BARRAMENTO;

                divisor      <= 0;
                temporizador <= 999;

                forcar_nivel_baixo <= '0';
                operacao <= CONFIGURAR_SENSOR;

                indice_bit <= 0;
                dados      <= (others => '0');

                temperatura_bruta <= (others => '0');
                valido <= '0';
                erro   <= '0';

            elsif divisor < 49 then
                divisor <= divisor + 1;

            else
                divisor <= 0;

                if temporizador > 0 then
                    temporizador <= temporizador - 1;

                else

                    case estado is

                        when VERIFICAR_BARRAMENTO =>
                            if dq_sincronizado = '1' then
                                forcar_nivel_baixo <= '1';
                                temporizador <= 499;
                                estado <= RESET_BAIXO;
                            else
                                estado <= FALHA;
                            end if;

                        when RESET_BAIXO =>
                            forcar_nivel_baixo <= '0';
                            temporizador <= 69;
                            estado <= PRESENCA;

                        when PRESENCA =>
                            if dq_sincronizado = '0' then
                                temporizador <= 429;
                                estado <= FIM_RESET;
                            else
                                estado <= FALHA;
                            end if;

                        when FIM_RESET =>
                            if dq_sincronizado = '1' then
                                indice_bit <= 0;
                                estado <= INICIO_ESCRITA;
                            else
                                estado <= FALHA;
                            end if;

                        when INICIO_ESCRITA =>
                            forcar_nivel_baixo <= '1';

                            if comandos(indice_bit) = '0' then
                                temporizador <= 64;
                            else
                                temporizador <= 5;
                            end if;

                            estado <= ESCRITA_BAIXO;

                        when ESCRITA_BAIXO =>
                            forcar_nivel_baixo <= '0';

                            if comandos(indice_bit) = '0' then
                                temporizador <= 4;
                            else
                                temporizador <= 63;
                            end if;

                            estado <= FIM_ESCRITA;

                        when FIM_ESCRITA =>

                            if indice_bit < ultimo_bit_comando then
                                indice_bit <= indice_bit + 1;
                                estado <= INICIO_ESCRITA;

                            elsif operacao = CONFIGURAR_SENSOR then
                                operacao <= CONVERTER;
                                estado <= VERIFICAR_BARRAMENTO;

                            elsif operacao = CONVERTER then
                                -- Margem sobre os 187,5 ms do datasheet.
                                temporizador <= TEMPO_CONVERSAO_US - 1;
                                estado <= AGUARDAR_CONVERSAO;

                            else
                                -- Inicia a leitura dos 16 bits.
                                indice_bit <= 0;
                                dados <= (others => '0');
                                estado <= INICIO_LEITURA;
                            end if;

                        when AGUARDAR_CONVERSAO =>
                            operacao <= LER;
                            estado <= VERIFICAR_BARRAMENTO;

                        when INICIO_LEITURA =>
                            forcar_nivel_baixo <= '1';
                            temporizador <= 2;
                            estado <= LEITURA_BAIXO;

                        when LEITURA_BAIXO =>
                            forcar_nivel_baixo <= '0';
                            temporizador <= 9;
                            estado <= AMOSTRAR_LEITURA;

                        when AMOSTRAR_LEITURA =>
                            dados(indice_bit) <= dq_sincronizado;

                            temporizador <= 56;
                            estado <= FIM_LEITURA;

                        when FIM_LEITURA =>

                            if dq_sincronizado /= '1' then
                                estado <= FALHA;

                            elsif indice_bit < 15 then
                                indice_bit <= indice_bit + 1;
                                estado <= INICIO_LEITURA;

                            elsif temperatura_recebida >= to_signed(-880, 16)
                              and temperatura_recebida <= to_signed(2000, 16)
                            then

                                temperatura_bruta <= temperatura_recebida;

                                valido <= '1';
                                erro   <= '0';

                                operacao <= CONVERTER;

                                -- Proxima conversao sem pausa artificial.
                                estado <= VERIFICAR_BARRAMENTO;

                            else
                                estado <= FALHA;
                            end if;

                        when FALHA =>
                            forcar_nivel_baixo <= '0';

                            valido <= '0';
                            erro   <= '1';

                            operacao <= CONFIGURAR_SENSOR;

                            temporizador <= TEMPO_RETENTATIVA_US - 1;
                            estado <= VERIFICAR_BARRAMENTO;

                    end case;
                end if;
            end if;
        end if;
    end process;

end architecture;
